# X6 Chat 国内版

用国内 X6 账号登录、直接使用站点全部模型的 AI 对话客户端（Android）。

仓库：[saigonyangan-dev/x6-chat-cn](https://github.com/saigonyangan-dev/x6-chat-cn) · [English](README_EN.md)

生产站点：`https://x6.huibuluo.com`（开发站可用 `--dart-define=X6_CN_SITE_URL=https://test.huibuluo.com`）

## 它做什么

- **一个账号，全部模型**：手机号短信或邮箱登录国内站，不用自己填 API Key。新手机号由服务端自动注册。
- **按模型自动选协议**：每个模型走 OpenAI Chat、Responses、Anthropic Messages 还是 Gemini，由签名规则决定。App 启动时拉取最新规则并验签（Ed25519），验签失败就用上一份缓存或内置规则。规则未覆盖的模型回落到 OpenAI 兼容接口。
- **直连国内站**：不再选择国内/全球线路。模型网关地址以登录后 bootstrap 返回的 `base_url` 为准。
- **数据在本机**：对话、设置、文件都存在手机上，可自行备份到 WebDAV 或 S3（备份会去掉密钥和登录令牌）。
- **保留完整能力**：联网搜索、MCP、技能、记忆、识图、工作区等功能沿用上游 Kelivo。

本应用可与国际版 `ai.x6.chat`、上游 Kelivo 同时安装（applicationId：`ai.x6.chat.cn`）。

## 当前状态

测试阶段。只出 Android arm64。

## 从源码构建

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true
```

开发 / 预发站点：

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true \
  --dart-define=X6_CN_SITE_URL=https://test.huibuluo.com
```

签名规则文件不在仓库内（见 `assets/x6/README.md`）。`--dart-define=X6_BUILD=false` 时构建出的是原版 Kelivo。

## 代码结构

x6 相关改动集中在 `lib/x6/`、`test/x6/`、`assets/x6/`、`android/app/src/x6/`，其余是对上游文件的少量接入点。

## 致谢与许可

X6 Chat 基于 [Kelivo](https://github.com/Chevey339/kelivo)（作者 Chevey339）修改，感谢上游的出色工作。本项目沿用 AGPL-3.0 许可（见 `LICENSE`）。
