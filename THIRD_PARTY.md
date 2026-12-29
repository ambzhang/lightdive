# 第三方组件 · Third-party components

轻指项目的 Apache-2.0 许可适用于项目自身的代码。下列组件各自保留原有许可和版权声明。

The Apache-2.0 license covers Lightdive's own code. Each component keeps its own copyright and license terms.

| 组件 / Component | 来源 / Source | 许可与用途 / License and use |
| --- | --- | --- |
| CAM++ | [3D-Speaker](https://www.modelscope.cn/models/iic/speech_campplus_sv_zh-cn_16k-common) · [sherpa-onnx model](https://github.com/k2-fsa/sherpa-onnx/releases/tag/speaker-recongition-models) | [Apache-2.0](LICENSE) · offline speaker matching, pinned by SHA-256 |
| VoxLock 1.2 | [Arbaz Siddiqui, ONNX models](https://github.com/arbazsiddiqui/voxlock/releases/tag/sherpa-onnx-models-v2) | [Apache-2.0](LICENSE) · on-device target speaker isolation, unmodified enroll and int8-full chunk models. SHA-256 checks in [build-voice-focus.sh](Tools/build-voice-focus.sh). |
| Pion WebRTC | [v4.1.6](https://github.com/pion/webrtc/tree/v4.1.6) | MIT · WebRTC media and event transport. Dependencies are pinned in [go.mod](Tools/LivePeer/go.mod) and [go.sum](Tools/LivePeer/go.sum). |
| Opus | [Xiph 1.5.2](https://downloads.xiph.org/releases/opus/opus-1.5.2.tar.gz) | The build verifies the archive digest in [build-live.sh](Tools/build-live.sh) and bundles COPYING and the Go and dependency license files. |
| aiortc | [Project](https://github.com/aiortc/aiortc) | Optional independent receiver for loopback tests only. Excluded from the application. |
| sherpa-onnx | [v2.0.4 C API](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4/sherpa-onnx/c-api), [Intel libraries](https://www.npmjs.com/package/sherpa-onnx-darwin-x64/v/2.0.4) | [Apache-2.0](Vendor/Sherpa/LICENSE) · streaming recognition, C header included |
| ONNX Runtime | [Microsoft](https://github.com/microsoft/onnxruntime) | [MIT](Vendor/Sherpa/ONNXRuntime-LICENSE) · bundled in the Intel runtime package |
| llama.cpp / ggml | [llama.rn 0.13.0](https://www.npmjs.com/package/llama.rn/v/0.13.0) · [upstream](https://github.com/ggml-org/llama.cpp) | [MIT](Vendor/Planner/llama-LICENSE) · builds only the CPU backend and Qwen2 factory, with generated changes confined to the build cache |
| Qwen2.5-1.5B-Instruct | [Qwen2.5-1.5B-Instruct GGUF](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) | [Model license](Vendor/Planner/Qwen-LICENSE) · weights provided separately |
| X-ASR | [Project](https://github.com/Gilgamesh-J/X-ASR) · [X-ASR](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2) | Separate download. Check the upstream model terms before redistribution. |

语音包下载校验值来自 [Open Skydive](https://github.com/ambzhang/open-skydive/blob/main/desktop/speech.mjs)。本项目参考了它的离线语音流程，以及 [Freefall](https://github.com/walidboulanouar/freefall) 的进程定向事件思路。

The X-ASR archive SHA-256 is `8a6fca056e1a342546edd78be4d50274e2c01898e7b8ae8fc336f6410319c399`, as recorded by Open Skydive. The design draws on Open Skydive's offline voice flow and Freefall's process-targeted events. No model weights or precompiled runtimes are included in the source tree.
