# Spk

macOS 菜单栏语音输入工具 · 按住 Fn 键即可录音

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue) ![Swift](https://img.shields.io/badge/Swift-5.9-orange)

## 功能简介

- 按住 `Fn` 键开始录音，松开后自动将转录文字注入当前输入框
- 使用 Apple 原生 Speech Recognition，支持中文（zh-CN）、英文等多语言
- 悬浮 HUD 实时显示录音状态与转录内容
- 按两次 `Esc` 丢弃本次听写（第一次进入确认态，2.5 秒内再按一次才丢弃）
- 可选接入 OpenAI 兼容接口对文字进行 LLM 精炼
- 插入前自动去掉“嗯 / 呃 / um”等口水词，并支持自定义词汇纠正
- 粘贴兼容 Electron / Chromium 应用（Slack、VS Code、Discord 等），恢复剪贴板时不会覆盖你新复制的内容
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

**无需手动操作**：证书不存在时 `make` 会自动调用 [Scripts/setup-signing.sh](Scripts/setup-signing.sh) 创建（10 年有效期）。首次签名时钥匙串可能弹出「codesign 想使用密钥」的提示，点「始终允许」即可。

> **如果更换了证书**：签名身份变化会让旧授权失效，需要执行 `tccutil reset All com.box.spk` 清除旧记录后重新授权。

### CI 发布签名

GitHub Actions 从仓库 secrets 导入同一张证书，因此 Release 产物的签名身份与本地构建一致：

| Secret | 内容 |
| --- | --- |
| `SIGNING_CERT_P12` | `Spk Local Code Signing` 的 p12，base64 编码 |
| `SIGNING_CERT_PASSWORD` | 导出 p12 时设置的密码 |

未配置这两个 secret 时会自动回退为 ad-hoc 签名，发布流程不会中断。

### 本地打包与上传 Release（推荐，避开 CI 排队）

GitHub 托管的 `macos-latest` runner 偶尔会长时间排队甚至被取消。项目提供了 `Scripts/release.sh`，在本机用同一条 `make` 流水线与同一个 `Spk Local Code Signing` 证书构建签名，打包后自动校验签名、`Assets.car` 与资源包完整性，且每次都从零生成 zip（不会出现 zip 里叠多个旧 App 的问题）。

```bash
# 只在本地产出并校验 .build/Spk.zip（不上传任何东西）
./Scripts/release.sh

# 本地打包并直接发布到 GitHub Release（使用 gh CLI，可用 https_proxy 走代理）
./Scripts/release.sh --upload v1.7.1 --latest --notes-file release_notes.md
```

产物签名证书与本机日常运行完全一致，不会触发权限失效。如需强制全量重编译可加 `--clean`。

## 权限要求

首次启动需授权以下系统权限（系统设置 → 隐私与安全性）：

- 麦克风（录音）
- 语音识别
- 辅助功能（全局快捷键监听）
- 输入监控（macOS 26+ 对键盘事件监听的要求）

## 配置

点击菜单栏图标进入设置，可配置：

- 识别语言：zh-CN / en-US / zh-TW / ja-JP / ko-KR
- 自动去口水词、自定义词汇（在「通用」标签页）
- LLM 精炼接口（OpenAI 兼容，可留空跳过）

---

## 致谢

- 提示词来源：[yetone/voice-input-src](https://github.com/yetone/voice-input-src)
- 提示词由 Claude 优化
- 代码由 Gemini CLI 生成
