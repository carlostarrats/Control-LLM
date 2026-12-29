# Control LLM

A private AI chat app for iPhone and iPad. The models run on your device: no account, no server, and your chats, voice and files never leave it. [Get it on the App Store](https://apps.apple.com/us/app/control-llm-interface/id6752229004?mt=8).

## What it does

- **Seven small models, run on the device's GPU.** Download the ones you want: LFM2.5 1.2B and 2.6B, LFM3 1.7B, Qwen3.5 2B, SmolLM3 3B, Granite 4.2 3B and Gemma 4 E2B. After a model is downloaded, the app works offline.
- **Talk or type.** Tap the wave next to the text box to dictate. On the avatar screen, have a spoken conversation: it listens, answers out loud, then listens again. Speech recognition and voices are Apple's and run on the device.
- **Attach a file or photo.** PDFs, text, Markdown, CSV, JSON, RTF and photos. Ask follow-up questions while it stays attached. For long files, each question gets the parts that match it, or the pages you name ("what does page 12 say?"). Text in photos and scanned PDFs is read on the device.
- **One question per page.** Flip between questions; chats are cleared when you close the app.
- **Make it yours.** Colors, avatars and 12 app icons.
- **Report an answer.** The flag next to an answer opens a short web form, so you can tell us when a model gets something wrong or harmful. Nothing is sent unless you press Send.

Small models make mistakes. Don't rely on them for legal, financial or medical advice.

## Privacy

See the [privacy policy](privacy-policy.md). In short: the app goes online only to download the models you choose from Hugging Face, and to open the report form if you use it.

## How it's built

- SwiftUI app for iOS 18.5 and later, one app for iPhone and iPad.
- [llama.cpp](https://github.com/ggml-org/llama.cpp) (b13759) built as a static library and called through a small C bridge, with Metal for the GPU.
- Models are GGUF files from Hugging Face, checked against a SHA-256 hash after download.
- The report form is a Cloudflare Worker in [`report-form/`](report-form/).

## Documentation

[docs/STATUS.md](docs/STATUS.md) describes where the app and its release stand. [AGENTS.md](AGENTS.md) has the commands and gotchas for working on the code.

## Issues & Questions

If you find a problem or have a question, open an [issue](https://github.com/carlostarrats/Control-LLM/issues). Bug reports, feature requests and general feedback are welcome.

## License

This project is licensed under the Apache License 2.0. See the [LICENSE](LICENSE) file for details.

## Usage

This is an open source project. You may:
- View and study the code
- Use the code for personal or commercial purposes
- Modify the code for your own use
- Distribute the code (with proper attribution)

## Contributing

This project is not accepting outside contributions right now. The code is provided for reference and learning.

## Copyright

Copyright 2025–2026 Carlos Tarrats. All rights reserved.
