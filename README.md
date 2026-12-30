# Claude Usage Bar

<a name="en"></a>**English** | [中文](#zh)

A small macOS menu bar app that shows how much of your Claude plan you have used: the current session and the current week, as `7%/1%`.

![Menu bar and menu](docs/img/menu.png)

> This is an unofficial tool. It reads the same usage numbers as Claude Code's `/usage` command, from an endpoint that is not publicly documented, so it may stop working if that changes.

## Before you start

- macOS 13 or later on Apple silicon, with the Xcode Command Line Tools (`xcode-select --install`) to compile it.
- [Claude Code](https://docs.claude.com/en/docs/claude-code) installed and signed in (`claude auth login`). The app uses that sign-in; it has no login of its own.

## Main features

1. **Session and week in the menu bar.** A cat icon followed by `session% / week%`. A number turns red at 80% or more.
2. **Reset times in the menu.** Click the icon to see when the session and the week reset, when it last updated, and **Refresh Now** (⌘R).
3. **Updates on its own.** It refreshes every 5 minutes and renews the sign-in token when it is about to expire.
4. **Sign in from the menu.** If the Claude Code sign-in has expired, the menu shows **Sign In to Claude…**, which opens the browser sign-in. No terminal needed.
5. **The cat notices where you are.** In the Claude desktop app the cat is solid; in any other app it turns grey with a 💢. With two screens, the cat on the screen you are not using is the angry one.
6. **Works with menu bar managers.** If the menu bar manager Thaw hides the icon, the app draws it next to Thaw's own icons instead.

## How to use it

1. Download or clone this repo.
2. Run `./install.sh`. It compiles the app to `~/Applications/Claude Usage Bar.app` and starts it at login.
3. The icon appears in the menu bar. Run `./install.sh` again after you change the code.

To uninstall:

```bash
launchctl bootout "gui/$(id -u)/local.claude-usage-bar"
```

```bash
rm -rf ~/Applications/"Claude Usage Bar.app" ~/Library/LaunchAgents/local.claude-usage-bar.plist
```

## How it works

1. Reads the Claude Code sign-in from the macOS Keychain (item `Claude Code-credentials`) with `/usr/bin/security`, so no Keychain prompt appears.
2. Asks `api.anthropic.com` for the usage numbers. If the token is about to expire, it renews it and saves it back, so Claude Code stays signed in too.
3. Draws the numbers into the menu bar icon.

## Customisation

- Icon, colours and the 80% warning level are near the top of `main.swift` (`cat.fill`, `color(_:)`).
- The refresh interval is the `300` second timer in `main.swift`.

## Notes / Issues recorded

- **The icon disappeared with a menu bar manager.** On macOS 27, Thaw (Standard hiding) can stop the system drawing icons it has not placed, without telling the app. The app now checks whether Thaw is running and, if so, draws a small floating window next to Thaw's icons.
- **Thaw marked the icon as "stranded".** Thaw recognises icons by their window title, and the title used to be the changing percentage. The text is now drawn into the image and the title is left empty.
- **Accessibility permission reset after every rebuild.** Ad-hoc signatures change on each build. `install.sh` signs with a fixed local certificate if you have one, so the permission survives reinstalls.

## Privacy

Your sign-in stays in your own Keychain. The app only talks to `api.anthropic.com` and `platform.claude.com`, and stores nothing else. The numbers in the screenshot are from a real menu bar; nothing personal is shown.

## Licence

[MIT](LICENSE)

---

<a name="zh"></a>

# Claude Usage Bar

[English](#en) | <strong>中文</strong>

一个 macOS 菜单栏小工具，显示你的 Claude 套餐用了多少：当前会话和本周，写成 `7%/1%`。

![菜单栏和菜单](docs/img/menu.png)

> 这是非官方工具。它读的用量和 Claude Code 的 `/usage` 命令一样，来自一个没有公开文档的接口；接口变了就可能用不了。

## 开始之前

- macOS 13 或更新、Apple 芯片，装好 Xcode 命令行工具（`xcode-select --install`）用来编译。
- 装好 [Claude Code](https://docs.claude.com/en/docs/claude-code) 并登录（`claude auth login`）。小工具用的就是这份登录，自己不另外登录。

## 主要功能

1. <strong>菜单栏显示会话和本周用量。</strong>一只小猫加 `会话% / 本周%`，超过 80% 的数字变红。
2. <strong>菜单里看重置时间。</strong>点图标看会话和本周什么时候重置、上次更新时间，还有「Refresh Now」（⌘R）。
3. <strong>自己更新。</strong>每 5 分钟刷新一次，登录令牌快过期时自己续上。
4. <strong>菜单里直接登录。</strong>Claude Code 的登录过期时，菜单里出现「Sign In to Claude…」，点了打开浏览器登录，不用开终端。
5. <strong>小猫知道你在哪。</strong>在 Claude 桌面程序里小猫是实心的；切到别的程序，小猫变灰、头上冒 💢。接两块屏时，你没在用的那块屏上的小猫是生气的。
6. <strong>和菜单栏管理工具一起用。</strong>菜单栏管理工具 Thaw 把图标藏掉时，小工具改成贴着 Thaw 的图标自己画出来。

## 使用方法

1. 下载或克隆这个仓库。
2. 运行 `./install.sh`：编译成 `~/Applications/Claude Usage Bar.app`，并设成登录时自动启动。
3. 菜单栏出现小猫。改了代码后再运行一次 `./install.sh` 就行。

卸载：

```bash
launchctl bootout "gui/$(id -u)/local.claude-usage-bar"
```

```bash
rm -rf ~/Applications/"Claude Usage Bar.app" ~/Library/LaunchAgents/local.claude-usage-bar.plist
```

## 工作流程

1. 用 `/usr/bin/security` 从 macOS 钥匙串读 Claude Code 的登录（`Claude Code-credentials`），不会弹钥匙串授权框。
2. 向 `api.anthropic.com` 取用量。令牌快过期时续上并写回钥匙串，Claude Code 那边也保持登录。
3. 把数字画进菜单栏图标。

## 自定义

- 图标、颜色和 80% 的提醒线在 `main.swift` 前面（`cat.fill`、`color(_:)`）。
- 刷新间隔是 `main.swift` 里 `300` 秒的定时器。

## 问题记录

- <strong>装了菜单栏管理工具后图标不见了。</strong>macOS 27 上，Thaw（Standard 隐藏方式）开着时，系统会悄悄不画它没排进去的图标，也不告诉程序。现在小工具会看 Thaw 在不在运行，在的话就贴着 Thaw 的图标自己画一个小浮窗。
- <strong>Thaw 把图标标成「stranded」。</strong>Thaw 按图标窗口的标题认图标，原来标题就是一直在变的百分比。现在文字画进图片里，标题留空。
- <strong>每次重新编译，辅助功能权限都要重开。</strong>临时签名每次编译都变。`install.sh` 有固定的本机证书时就用它签，重装后权限还在。

## 隐私

登录信息只在你自己的钥匙串里。小工具只连 `api.anthropic.com` 和 `platform.claude.com`，不存别的东西。截图里的数字来自真实的菜单栏，没有个人信息。

## 许可证

[MIT](LICENSE)
