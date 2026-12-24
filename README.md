# AI Siri 6

> **微积分制作 / Made by 微积分**

**Revive the original iOS 6.1.3 SpringBoard Siri on iPhone 4s (`armv7`) with modern multimodal AI — with ZERO middleman server.**

在 2011 年的 **iPhone 4s (iOS 6.1.3)** 上复活原汁原味的 SpringBoard 亚麻布 Siri，直接接入现代 OpenAI 兼容 / 千问多模态大模型，**无需任何中转服务器**，手机连上 Wi-Fi 即可独立运行。

---

## Features / 核心特性

- **100% Native iOS 6 SpringBoard Siri UI**：保留原版亚麻布背景、经典金属麦克风声波光环与原生对话气泡，自动绕过停服的苹果 Siri 激活校验。
- **Zero Middleman Server (Built-in mbedTLS 3.6.2)**：在 32 位 `armv7` 插件中静态内置现代 `mbedTLS 3.6.2`，绕过 iOS 6 仅支持 TLS 1.0 的系统限制，直接通过 TLS 1.2 / 1.3 连接公网 HTTPS API。
- **OpenAI-Compatible & Qwen Multimodal**：
  - 支持标准 OpenAI `/audio/transcriptions` (Whisper) 与千问多模态 `input_audio` 直传识别；
  - 支持 `/chat/completions` 多轮对话与原生联网搜索（`enable_search`）；
  - 支持 **真人情感 AI 语音**（`qwen3-tts-flash` / OpenAI `/audio/speech`）与 **iOS 6 本机语音**（`VSSpeechSynthesizer`）随时切换。
- **Visual Intelligence & Screen Analysis（拍照识物 & 截屏理解）**：
  - 「帮我看看这是什么」：静默调用 4s 后置摄像头自动曝光拍照并交由多模态 AI 识别/翻译/解题；
  - 「帮我看看当前屏幕上写了什么」：截取当前屏幕画面交由 AI 解读。
- **18 Built-in Function Calling Device Controls（语音控机）**：
  - 开关手电筒、调节屏幕亮度、调节系统音量、查询电量与时间、打开本机任意 App、控制音乐播放（播放/暂停/切歌）、倒计时、指定时间闹钟、记备忘与读备忘、读写剪贴板、Safari 直达网页、一键锁屏、拨打电话；
  - **一句话切换音色与角色扮演**（如「换个男声和我聊天」「扮演幽默东北大哥」「恢复默认人设」）。

---

## Requirements / 运行环境

- **Device**: iPhone 4s (`iPhone4,1`, `armv7`) running **iOS 6.1.3** (jailbroken)
- **Cydia Dependencies**: `Cydia Substrate` (`mobilesubstrate`), `PreferenceLoader` (`preferenceloader`)

---

## Installation / 安装方法

### Option 1: Direct `.deb` install (Recommended)
1. Download `releases/com.aisiri6.tweak_1.0.0_iphoneos-arm.deb`.
2. Install via **iFile / Filza** on device, or over SSH:
   ```bash
   scp releases/com.aisiri6.tweak_1.0.0_iphoneos-arm.deb root@<DEVICE_IP>:/tmp/
   ssh root@<DEVICE_IP> "dpkg -i /tmp/com.aisiri6.tweak_1.0.0_iphoneos-arm.deb && killall -9 SpringBoard"
   ```
   *(Tip: On Linux with `usbmuxd`, you can also use the included `usbmux_nc.py` as an SSH `ProxyCommand` over USB without needing Wi-Fi SSH.)*

### Option 2: Configure in Settings
Open **Settings -> AI Siri 6** on your iPhone 4s and fill in:
- **Base URL**: OpenAI-compatible base URL including `/v1` (e.g. `https://api.openai.com/v1` or DashScope/Qianwen compatible-mode `/v1`)
- **API Key**: Your API key
- **Chat Model**: e.g. `gpt-4o-mini` / `qwen3.8-flash`
- **STT Model**: e.g. `whisper-1` / `qwen3.8-omni-flash`
- **TTS Mode**: `iOS 6 本机语音` or `AI 真人语音` (`qwen3-tts-flash` / `tts-1`)

Then long-press the **Home button** to summon native iOS 6 Siri!

---

## Build from Source (Linux x86_64 + Theos) / 从源码编译

1. Install [Theos](https://theos.dev/), the Linux iOS toolchain, and `iPhoneOS9.3.sdk` under `$THEOS/sdks/`.
2. Cross-compile mbedTLS 3.6.2 for `armv7` targeting iOS 6.0:
   ```bash
   chmod +x scripts/build_mbedtls.sh
   ./scripts/build_mbedtls.sh
   ```
3. Build and package `.deb`:
   ```bash
   make package FINALPACKAGE=1
   ```

---

## License

MIT License. See [LICENSE](LICENSE).
