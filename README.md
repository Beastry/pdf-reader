# PDF Reader

**Provisional name only.** PDF Reader is a temporary working name. The official product name and mascot are **not** decided. Do not treat this name, or any window text, as a final brand.

Repository: [Beastry/pdf-reader](https://github.com/Beastry/pdf-reader)

Idea source: [Beastry/ideas#2](https://github.com/Beastry/ideas/issues/2)

This repository is a native **macOS** app written with Swift and SwiftUI. It opens a local PDF, shows the pages, and keeps a library of those documents on this Mac. Opening a document from the library again returns to the last page you were reading. That page is stored in the library on this Mac and is not written into the PDF. When the open PDF has selectable text, **Read Aloud** speaks it with the Mac’s system voice. It does not annotate, bookmark inside the PDF, merge, split, or edit PDFs, and it does not sync to a cloud or other platforms.

The provisional bundle identifier is `app.beastry.pdfreader`. A license has not been chosen. In-app labels are English for now.

## Build and run (Xcode)

Requirements: a Mac with Xcode installed (macOS SDK included). The app's deployment target is macOS 14.0. No signing team, notarization, Sparkle, Homebrew, or release CI is configured.

1. Clone this repository and open `PDFReader.xcodeproj` in Xcode.
2. Select the **PDFReader** scheme and the **My Mac** run destination.
3. Leave signing unset for distribution. If Xcode asks for a team, choose **Sign to Run Locally** and do not select a Developer ID, a notarization profile, or a distribution certificate. The project does not contain a development team or signing keys.
4. Choose **Product → Run** (⌘R).

## Open a PDF and use the library

1. In the app, choose **Open PDF…** (toolbar, the empty-library button, or **File → Open PDF…**, shortcut ⌘O).
2. Choose one or more local PDF files. Each file that can be read is added to the library, and the first of those opens in the reader. Scroll to move through the pages, or use **Previous Page** and **Next Page** (⌘↑ and ⌘↓).
3. Added files appear in the **Library** list. Select a row to open that document again, on the last page you were reading. Each document remembers its own page.
4. Quit the app and launch it again. The library list is still there. Select a document to reopen it on that page. A document you have not paged through, including one just added, still opens on page 1.

**Remove from Library** drops the entry from the list only. It does not delete the file on disk.

### How the library is stored

App Sandbox stays on. Two entitlements make user-selected files work across launches:

- `com.apple.security.files.user-selected.read-only` — read files chosen in the open panel.
- `com.apple.security.files.bookmarks.app-scope` — create and resolve app-scoped security-scoped bookmarks.

Choosing a PDF creates a read-only security-scoped bookmark. The library metadata (display name, bookmark data, the date added, and the last page read) is written to `library.json` inside the sandbox container:

`~/Library/Containers/app.beastry.pdfreader/Data/Library/Application Support/app.beastry.pdfreader/library.json`

The PDF itself is not copied into the app, and its bytes are not modified. The last page is stored only in `library.json`. After a restart, choosing a library row resolves that bookmark and calls `startAccessingSecurityScopedResource()` so the original file can be read again. If the file was moved, the bookmark can still resolve. If it cannot, the app reports the error and the row can be removed. Other library rows are left as they are. If macOS marks a bookmark stale, the app renews it on the next successful open.

## Read a PDF aloud

With a PDF already open in the reader, a **Read Aloud** bar sits above the page. The same actions are in the **Read Aloud** menu (⇧⌘R start, ⇧⌘P pause, ⇧⌘. stop).

1. **Start** speaks the open document with the Mac’s built-in system voice (`AVSpeechSynthesizer`). Speech is synthesized on this Mac. The app does not upload the PDF and does not sign in to a cloud text-to-speech service.
2. **Pause** pauses speech. **Start** again resumes from that pause.
3. **Stop** stops speech. It does not continue.

Read-aloud uses the text layer PDFKit can already read (`PDFPage.string`, the page attributed string, and the selectable text in the page crop box). It speaks that text from the first page through the last. It does not run OCR.

If the PDF has no extractable text, such as a scan or an image-only file, the bar shows **Text could not be extracted from this PDF.** Nothing is spoken.

No entitlement was added for speech. App Sandbox stays on, including the existing read-only file access. There is no network entitlement.

## 说明

**暂定名：PDF Reader。** 这只是临时名称。正式产品名和吉祥物都还没有确定，请不要把当前名称或窗口里的文字当成最终品牌。

仓库：[Beastry/pdf-reader](https://github.com/Beastry/pdf-reader)

想法来源：[https://github.com/Beastry/ideas/issues/2](https://github.com/Beastry/ideas/issues/2)

这是一个原生 macOS 应用（Swift / SwiftUI）。它可以打开本地 PDF、显示页面，并把这些文档记在这台 Mac 上的资料库里。从资料库再次打开一份文档时，会回到上次阅读的那一页。这一页记在这台 Mac 的资料库里，不会写进 PDF 文件。打开的 PDF 如果带有可选中文本，**Read Aloud** 会用 Mac 的系统语音朗读。没有 PDF 内标注或书签、合并、拆分或编辑，也没有云同步或其他平台版本。

临时 Bundle ID：`app.beastry.pdfreader`。许可证尚未由维护者决定，本仓库没有添加许可证。窗口里的按钮目前是英文。

### 在 Xcode 中构建并运行

需要一台安装了 Xcode 的 Mac（自带 macOS SDK）。部署目标是 macOS 14.0。没有配置签名团队、公证、Sparkle、Homebrew 或发布用 CI。

1. 克隆本仓库，用 Xcode 打开 `PDFReader.xcodeproj`。
2. Scheme 选择 **PDFReader**，运行目标选择 **My Mac**。
3. 不要配置发布签名。如果 Xcode 要求选择 Team，请使用 **Sign to Run Locally**（本地签名以便运行），不要选择 Developer ID、公证描述文件或发布证书。工程里没有开发团队，也没有签名密钥。
4. 选择 **Product → Run**（⌘R）。

### 打开 PDF 并使用资料库

1. 在应用里选择 **Open PDF…**（工具栏、资料库为空时的按钮，或菜单 **File → Open PDF…**，快捷键 ⌘O）。
2. 选择一个或多个本地 PDF。能读开的文件会加入资料库，其中第一个会在阅读区打开。可以滚动阅读，也可以用 **Previous Page** 和 **Next Page**（⌘↑ 和 ⌘↓）翻页。
3. 加入的文件会出现在 **Library** 列表中。点某一行会再次打开该文档，并回到上次阅读的那一页。每份文档各自记住自己的页码。
4. 退出应用后重新打开。资料库列表还在。点选文档会从那一页再次打开。还没有翻过页的文档（包括刚加入的）仍然从第 1 页打开。

**Remove from Library** 只从列表中移除记录，不会删除磁盘上的文件。

### 资料库如何保存

App Sandbox 保持开启。这两个权限让用户选中的文件在下次启动后仍可读取：

- `com.apple.security.files.user-selected.read-only`：读取在打开面板里选中的文件。
- `com.apple.security.files.bookmarks.app-scope`：创建并解析 app 范围的安全范围书签。

选择 PDF 时会生成只读的安全范围书签。资料库元数据（显示名、书签数据、加入日期，以及上次阅读的页码）写在沙盒容器内的 `library.json`：

`~/Library/Containers/app.beastry.pdfreader/Data/Library/Application Support/app.beastry.pdfreader/library.json`

PDF 本身不会被复制进应用，文件字节也不会被修改。上次阅读的页码只写在 `library.json` 里。重启之后，点选资料库中的一行会解析该书签并调用 `startAccessingSecurityScopedResource()`，从而再次读取原来的文件。文件被移动时，书签仍可能解析成功。如果解析失败，应用会提示错误，该行可以移除，其他资料库记录保持不变。如果系统把书签标为过期，下次成功打开时会更新书签。

### 朗读已打开的 PDF

阅读区已经打开一份 PDF 时，页面上方有 **Read Aloud**（朗读）一栏。菜单 **Read Aloud** 里也有同样的三项（⇧⌘R 开始，⇧⌘P 暂停，⇧⌘. 停止）。

1. **Start** 用 Mac 自带的系统语音朗读当前文档（`AVSpeechSynthesizer`）。语音在本机合成。应用不会上传 PDF，也不需要登录云端语音服务。
2. **Pause** 暂停。再次按 **Start** 从暂停处继续。
3. **Stop** 停止。停止后不会继续出声。

朗读使用 PDFKit 已经能读到的文本层（`PDFPage.string`、页面的属性字符串，以及页面裁剪框里的可选中文本），从第一页读到最后一页。不会做 OCR。

如果 PDF 没有可抽取文本（例如扫描件或纯图片），这一栏会显示 **Text could not be extracted from this PDF.**（无法提取文本）。此时不会出声。

朗读没有新增权限。App Sandbox 保持开启，原有的只读文件访问不变。没有网络权限。
