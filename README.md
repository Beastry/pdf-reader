# PDF Reader

**Provisional name only.** PDF Reader is a temporary working name. The official product name and mascot are **not** decided. Do not treat this name, or any window text, as a final brand.

Repository: [Beastry/pdf-reader](https://github.com/Beastry/pdf-reader)

Idea source: [Beastry/ideas#2](https://github.com/Beastry/ideas/issues/2)

This repository is a minimal native **macOS** app written with Swift and SwiftUI. It builds in Xcode and launches a placeholder window. It does not open PDFs, and it has no document library, annotations, bookmarks, merge/split, or editing.

The provisional bundle identifier is `app.beastry.pdfreader`. A license has not been chosen.

## Build and run (Xcode)

Requirements: a Mac with Xcode installed (macOS SDK included). The app's deployment target is macOS 14.0. No signing team, notarization, Sparkle, Homebrew, or release CI is configured.

1. Clone this repository and open `PDFReader.xcodeproj` in Xcode.
2. Select the **PDFReader** scheme and the **My Mac** run destination.
3. Leave signing unset for distribution. If Xcode asks for a team, choose **Sign to Run Locally** and do not select a Developer ID, a notarization profile, or a distribution certificate. The project does not contain a development team or signing keys.
4. Choose **Product → Run** (⌘R).

The app should launch and show a window with the provisional name and the word "Placeholder".

## 说明

**暂定名：PDF Reader。** 这只是临时名称。正式产品名和吉祥物都还没有确定，请不要把当前名称当成最终品牌。

想法来源：[https://github.com/Beastry/ideas/issues/2](https://github.com/Beastry/ideas/issues/2)

当前只有一个原生 macOS（Swift / SwiftUI）骨架：用 Xcode 在本机可以构建并启动，窗口是占位界面。还不能打开 PDF，也没有资料库、标注、书签、合并拆分或编辑。

临时 Bundle ID：`app.beastry.pdfreader`。许可证尚未由维护者决定，本仓库没有添加许可证。

### 在 Xcode 中构建并运行

需要一台安装了 Xcode 的 Mac（自带 macOS SDK）。部署目标是 macOS 14.0。没有配置签名团队、公证、Sparkle、Homebrew 或发布用 CI。

1. 克隆本仓库，用 Xcode 打开 `PDFReader.xcodeproj`。
2. Scheme 选择 **PDFReader**，运行目标选择 **My Mac**。
3. 不要配置发布签名。如果 Xcode 要求选择 Team，请使用 **Sign to Run Locally**（本地签名以便运行），不要选择 Developer ID、公证描述文件或发布证书。工程里没有开发团队，也没有签名密钥。
4. 选择 **Product → Run**（⌘R）。

应用启动后应出现一个窗口，显示暂定名和 “Placeholder”。
