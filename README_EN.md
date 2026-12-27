# X6 Chat Domestic Edition

An Android AI chat client that signs in to the domestic X6 site and uses every model on that site.

Repository: [saigonyangan-dev/x6-chat-cn](https://github.com/saigonyangan-dev/x6-chat-cn) · [中文](README.md)

Production site: `https://x6.huibuluo.com` (staging: `--dart-define=X6_CN_SITE_URL=https://test.huibuluo.com`)

- **One account, every model**: sign in with SMS or email; no API keys to paste. New phone numbers register on the server.
- **Protocol per model**: a signed rules file (Ed25519) decides OpenAI Chat, Responses, Anthropic Messages, or Gemini. Models the rules do not name fall back to the OpenAI-compatible API.
- **Domestic site only**: no China / global line picker. The model gateway is the `base_url` returned by bootstrap.
- **Local data**: chats, settings and files stay on the device; WebDAV or S3 backup strips keys and tokens.
- **Full feature set** from upstream Kelivo.

This app can sit beside international `ai.x6.chat` and upstream Kelivo (`applicationId`: `ai.x6.chat.cn`).

Status: in testing. Android arm64 only.

Build:

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true
```

Staging:

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true \
  --dart-define=X6_CN_SITE_URL=https://test.huibuluo.com
```

The signed rules file is not in this repository (see `assets/x6/README.md`). `--dart-define=X6_BUILD=false` builds stock Kelivo.

X6 changes live in `lib/x6/`, `test/x6/`, `assets/x6/` and `android/app/src/x6/`, plus small hooks in upstream files.

X6 Chat is a modified version of [Kelivo](https://github.com/Chevey339/kelivo) by Chevey339. Licensed under AGPL-3.0 (see `LICENSE`).
