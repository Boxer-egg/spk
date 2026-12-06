# Spk

macOS 菜单栏语音输入工具 · 按住 Fn 键即可录音

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue) ![Swift](https://img.shields.io/badge/Swift-5.9-orange)

## 功能简介

- 按住 `Fn` 键开始录音，松开后自动将转录文字注入当前输入框
- 使用 Apple 原生 Speech Recognition，支持中文（zh-CN）、英文等多语言
- 悬浮 HUD 实时显示录音状态与转录内容
- 可选接入 OpenAI 兼容接口对文字进行 LLM 精炼
- 纯菜单栏应用，不占 Dock，轻量常驻

## 快速开始

### 从源码构建

```bash
git clone https://github.com/Boxer-egg/spk.git
cd spk
make all
```

构建完成后，当前目录会出现 `Spk.app`，直接拖到「应用程序」文件夹即可。

### 下载预编译版本

前往 [Releases](https://github.com/Boxer-egg/spk/releases) 下载最新版 `Spk.zip`，解压后将 `Spk.app` 拖入「应用程序」文件夹。

> **注意：** 由于本应用使用 Ad-hoc 自签名，从浏览器下载后首次打开会被 macOS Gatekeeper 拦截。你可以选择以下任一方式解决：
>
> 1. **右键打开**：在「启动台」或「应用程序」文件夹中，按住 `Control` 键并点击 `Spk` → 选择「打开」→ 点击弹窗中的「仍要打开」。
> 2. **终端移除隔离属性**（推荐）：
>    ```bash
>    sudo xattr -rd com.apple.quarantine /Applications/Spk.app
>    ```

### 代码签名（Spk Local Code Signing）

`make` 的签名步骤使用名为 **Spk Local Code Signing** 的自签名证书（非 ad-hoc 签名）。这样做是为了让签名身份保持稳定：macOS 的权限系统（TCC）按签名身份识别应用，ad-hoc 签名每次重新编译身份都会变，导致麦克风、辅助功能等授权全部失效；固定证书后，授权一次永久有效。

首次构建前需要创建一次证书（约 10 秒）：

```bash
# 1. 生成自签名证书（含代码签名扩展用途）
openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout /tmp/spk_cs.key -out /tmp/spk_cs.crt -days 3650 \
  -subj "/CN=Spk Local Code Signing" \
  -addext "extendedKeyUsage=codeSigning" \
  -addext "keyUsage=critical,digitalSignature"

# 2. 打包为 p12 并导入登录钥匙串
openssl pkcs12 -export -out /tmp/spk_cs.p12 \
  -inkey /tmp/spk_cs.key -in /tmp/spk_cs.crt -passout pass:spklocal
security import /tmp/spk_cs.p12 -k ~/Library/Keychains/login.keychain-db \
  -P spklocal -T /usr/bin/codesign

# 3. 清理临时文件
rm -f /tmp/spk_cs.key /tmp/spk_cs.crt /tmp/spk_cs.p12
```

之后 `make` 即可正常签名。首次签名时钥匙串可能弹出「codesign 想使用密钥」的提示，点「始终允许」即可。

> **如果更换了证书**：签名身份变化会让旧授权失效，需要执行 `tccutil reset All com.box.spk` 清除旧记录后重新授权。

## 权限要求

首次启动需授权以下系统权限（系统设置 → 隐私与安全性）：

- 麦克风（录音）
- 语音识别
- 辅助功能（全局快捷键监听）
- 输入监控（macOS 26+ 对键盘事件监听的要求）

## 配置

点击菜单栏图标进入设置，可配置：

- 识别语言：zh-CN / en-US / zh-TW / ja-JP / ko-KR
- LLM 精炼接口（OpenAI 兼容，可留空跳过）

---

## 致谢

- 提示词来源：[yetone/voice-input-src](https://github.com/yetone/voice-input-src)
- 提示词由 Claude 优化
- 代码由 Gemini CLI 生成
