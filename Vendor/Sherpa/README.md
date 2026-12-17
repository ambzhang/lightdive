# 本机转写运行库

- Intel macOS 运行库取自 [sherpa-onnx-darwin-x64 2.0.4](https://www.npmjs.com/package/sherpa-onnx-darwin-x64/v/2.0.4) 的两个动态库，使用 [v2.0.4 的 C 接口](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4/sherpa-onnx/c-api)。构建时将副本放进应用的 Frameworks 目录并签名。许可证见 LICENSE 和 ONNXRuntime-LICENSE。
- 参考 [ambzhang/open-skydive](https://github.com/ambzhang/open-skydive) 的端点参数、缓存约定和快指令设计。轻指直接用 Swift 调用 C 接口，不需要启动 Electron 或 Node。
- [X-ASR 模型](https://github.com/Gilgamesh-J/X-ASR) 使用本机已有的 sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05。个人使用的应用包内置 encoder.int8.onnx、decoder.onnx、joiner.int8.onnx 和 tokens.txt。源码包不含模型权重。两个包均不含录音或个人 API 密钥。
