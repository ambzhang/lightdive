// LivePeer only transports media. Signaling and all user interaction stay in
// the parent process. Each run owns one peer and exits on EOF or disconnect.
package main

/*
#include <opus.h>
*/
import "C"

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sync"
	"time"
	"unsafe"

	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

type packet struct {
	Kind string
	Data []byte
}

var out sync.Mutex

func post(kind string, data []byte) {
	out.Lock()
	defer out.Unlock()
	if err := json.NewEncoder(os.Stdout).Encode(packet{kind, data}); err != nil {
		os.Exit(1)
	}
}

func main() {
	if err := run(); err != nil {
		post("error", []byte(err.Error()))
		os.Exit(1)
	}
}

func run() error {
	var rc C.int
	encoder := C.opus_encoder_create(24000, 1, C.OPUS_APPLICATION_VOIP, &rc)
	if encoder == nil || rc != 0 {
		return errors.New("opus")
	}
	defer C.opus_encoder_destroy(encoder)
	m := &webrtc.MediaEngine{}
	video := webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeH264, ClockRate: 90000,
		SDPFmtpLine:  "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
		RTCPFeedback: []webrtc.RTCPFeedback{{Type: "nack"}, {Type: "nack", Parameter: "pli"}, {Type: "ccm", Parameter: "fir"}}}
	audio := webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2, SDPFmtpLine: "minptime=10;useinbandfec=1"}
	if err := m.RegisterCodec(webrtc.RTPCodecParameters{RTPCodecCapability: video, PayloadType: 102}, webrtc.RTPCodecTypeVideo); err != nil {
		return err
	}
	if err := m.RegisterCodec(webrtc.RTPCodecParameters{RTPCodecCapability: audio, PayloadType: 111}, webrtc.RTPCodecTypeAudio); err != nil {
		return err
	}
	var setting webrtc.SettingEngine
	if len(os.Args) == 2 && os.Args[1] == "--loopback" {
		setting.SetIncludeLoopbackCandidate(true)
		setting.SetInterfaceFilter(func(s string) bool { return s == "lo0" || s == "lo" })
		setting.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	}
	api := webrtc.NewAPI(webrtc.WithMediaEngine(m), webrtc.WithSettingEngine(setting))
	peer, err := api.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		return err
	}
	defer peer.Close()
	peer.OnConnectionStateChange(func(s webrtc.PeerConnectionState) {
		if s == webrtc.PeerConnectionStateFailed {
			post("error", []byte("ice"))
		}
	})
	// The service can return audio on the speech transceiver. Drain it so
	// transcript replies remain silent and cannot feed back into the mic.
	peer.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
		go func() {
			for {
				if _, _, err := track.ReadRTP(); err != nil {
					return
				}
			}
		}()
	})
	add := func(cap webrtc.RTPCodecCapability, name string) (*webrtc.TrackLocalStaticSample, error) {
		t, e := webrtc.NewTrackLocalStaticSample(cap, name, "lightdive")
		if e != nil {
			return nil, e
		}
		direction := webrtc.RTPTransceiverDirectionSendonly
		if name == "speech" {
			direction = webrtc.RTPTransceiverDirectionSendrecv
		}
		tx, e := peer.AddTransceiverFromTrack(t, webrtc.RTPTransceiverInit{Direction: direction})
		if e != nil {
			return nil, e
		}
		go func() {
			buf := make([]byte, 4096)
			for {
				n, _, e := tx.Sender().Read(buf)
				if e != nil {
					return
				}
				if n >= 2 && buf[1] == 206 && name == "screen" {
					post("keyframe", nil)
				}
			}
		}()
		return t, nil
	}
	sound, err := add(audio, "speech")
	if err != nil {
		return err
	}
	screen, err := add(video, "screen")
	if err != nil {
		return err
	}
	dc, err := peer.CreateDataChannel("oai-events", nil)
	if err != nil {
		return err
	}
	dc.OnMessage(func(m webrtc.DataChannelMessage) {
		if len(m.Data) <= 2<<20 {
			post("event", m.Data)
		}
	})
	dc.OnClose(func() { post("error", []byte("closed")) })
	done := webrtc.GatheringCompletePromise(peer)
	offer, err := peer.CreateOffer(nil)
	if err != nil {
		return err
	}
	if err = peer.SetLocalDescription(offer); err != nil {
		return err
	}
	select {
	case <-done:
	case <-time.After(4 * time.Second):
		return errors.New("candidates")
	}
	post("offer", []byte(peer.LocalDescription().SDP))
	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 8192), 8<<20)
	var pcm []byte
	opus := make([]byte, 4000)
	last := time.Now()
	for scanner.Scan() {
		var item packet
		if err := json.Unmarshal(scanner.Bytes(), &item); err != nil {
			return errors.New("input")
		}
		switch item.Kind {
		case "answer":
			if err = peer.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: string(item.Data)}); err != nil {
				return errors.New("answer")
			}
		case "audio":
			pcm = append(pcm, item.Data...)
			for len(pcm) >= 960 {
				size := C.opus_encode(encoder, (*C.opus_int16)(unsafe.Pointer(&pcm[0])), 480, (*C.uchar)(unsafe.Pointer(&opus[0])), C.opus_int32(len(opus)))
				if size < 0 {
					return fmt.Errorf("opus %d", size)
				}
				if err = sound.WriteSample(media.Sample{Data: opus[:size], Duration: 20 * time.Millisecond}); err != nil {
					return errors.New("audio")
				}
				pcm = pcm[960:]
			}
		case "video":
			now := time.Now()
			duration := min(time.Second, max(30*time.Millisecond, now.Sub(last)))
			last = now
			if err = screen.WriteSample(media.Sample{Data: item.Data, Duration: duration}); err != nil {
				return errors.New("video")
			}
		case "message":
			if err = dc.SendText(string(item.Data)); err != nil {
				return errors.New("data")
			}
		case "close":
			if dc.ReadyState() == webrtc.DataChannelStateOpen {
				_ = dc.SendText("{\"type\":\"session.close\"}")
				time.Sleep(100 * time.Millisecond)
			}
			return nil
		default:
			return errors.New("kind")
		}
	}
	return scanner.Err()
}
