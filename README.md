# PDF Reader

**Provisional name only.** PDF Reader is a temporary working name. The official product name and mascot are **not** decided. Do not treat this name, or any window text, as a final brand.

Repository: [Beastry/pdf-reader](https://github.com/Beastry/pdf-reader)

Idea source: [Beastry/ideas#2](https://github.com/Beastry/ideas/issues/2)

This repository is a native **macOS** app written with Swift and SwiftUI. It opens a local PDF, shows the pages, and keeps a library of those documents on this Mac. Opening a document from the library again returns to the last page you were reading. That page is stored in the library on this Mac and is not written into the PDF. When the open PDF has selectable text, **Read Aloud** speaks it with the Mac’s system voice. A library document can also have named page bookmarks. Those bookmarks are stored in the library on this Mac and are not written into the PDF. When the open PDF has an outline PDFKit can read, the app lists that outline and can jump to the page for an entry. The outline is read only: it is not edited, not written back, and not copied into the named page bookmarks. The reader can jump to a given page by number. The reader can also find selectable text in the open PDF and jump to a match. That search is not OCR and does not upload the PDF. It does not annotate, merge, split, or edit PDFs, and it does not sync to a cloud or other platforms.

The provisional bundle identifier is `app.beastry.pdfreader`. A license has not been chosen. In-app labels are English for now.

## Build and run (Xcode)

Requirements: a Mac with Xcode installed (macOS SDK included). The app's deployment target is macOS 14.0. No signing team, notarization, Sparkle, Homebrew, or release CI is configured.

1. Clone this repository and open `PDFReader.xcodeproj` in Xcode.
2. Select the **PDFReader** scheme and the **My Mac** run destination.
3. Leave signing unset for distribution. If Xcode asks for a team, choose **Sign to Run Locally** and do not select a Developer ID, a notarization profile, or a distribution certificate. The project does not contain a development team or signing keys.
4. Choose **Product → Run** (⌘R).

## Open a PDF and use the library

1. In the app, choose **Open PDF…** (toolbar, the empty-library button, or **File → Open PDF…**, shortcut ⌘O).
2. Choose one or more local PDF files. Each file that can be read is added to the library, and the first of those opens in the reader. Scroll to move through the pages, or use **Previous Page** and **Next Page** (⌘↑ and ⌘↓). You can also jump to a given page by number. See **Go to a page**. You can find selectable text and jump to a match. See **Find text in the open PDF**.
3. Added files appear in the **Library** list. Select a row to open that document again, on the last page you were reading. Each document remembers its own page.
4. Quit the app and launch it again. The library list is still there. Select a document to reopen it on that page. A document you have not paged through, including one just added, still opens on page 1.

**Remove from Library** drops the entry from the list only. It does not delete the file on disk.

### Go to a page

PDF Reader is a provisional name.

With a PDF open, the page bar shows **Page N of M**. Choose **Go to Page…** on that bar, click **Page N of M**, or choose **Go → Go to Page…** (⇧⌘G). Type a page number and choose **Go**.

Page numbers start at 1 and match **Page N of M**. A confirmed page uses the same page change as **Previous Page**, **Next Page**, a page bookmark, and an outline entry, so the last page read is saved in the library on this Mac. The PDF file is not changed.

Invalid input is rejected. The reader stays on the current page, and the panel shows a message:

- Empty: enter a page number from 1 to the page count.
- Letters, decimals, signs, or anything else that is not a whole number: enter a whole page number from 1 to the page count. Digits only.
- 0, or a number past the last page: that page is outside this PDF. Enter a page from 1 to the page count.

Spaces around a whole number are ignored (`4` and ` 4 ` are the same page). These entries do not crash the app.

### Find text in the open PDF

PDF Reader is a provisional name.

With a PDF open, choose **Find…** in the toolbar or **Find → Find…** (⌘F). Type text and choose **Find**, or press Return in the field.

Find searches only the text layer PDFKit already exposes (`PDFDocument.findString`). It does not run OCR, does not upload the PDF, and does not write the PDF. The query is not saved in `library.json`.

Matching strategy:

- Leading and trailing spaces are ignored. A query that is empty after that is not searched, and the page does not change.
- The search is case-insensitive (`NSString.CompareOptions.caseInsensitive` only). `PDF` matches `pdf`.
- It is a substring search as PDFKit implements `findString`, not a whole-word search and not a regular expression.
- This app does not pass `.literal`, `.diacriticInsensitive`, `.widthInsensitive`, or `.backwards`, and it does not add its own case, diacritic, width, or locale folding. Diacritics and fullwidth characters follow whatever PDFKit does for case-insensitive `findString`. Accept a match when that call returns it.

When PDFKit returns at least one match, the reader shows the first match in the order `findString` returns and selects it with PDFKit’s selection. The page change uses the same path as **Previous Page**, **Next Page**, a page bookmark, an outline entry, **Go to Page**, and read-aloud page follow, so the last page read is saved in the library on this Mac.

**Find Next** (⌘G) and **Find Previous** (⌥⌘G) move through those matches and wrap around. **Find** again with the same text also moves to the next match. **Find Previous** uses ⌥⌘G because **Go to Page** already uses ⇧⌘G. A match on the page already on screen does not rewrite `library.json`. If this query does not already have matches, **Find**, **Find Next**, and **Find Previous** all start at the first match.

If nothing matches, the find bar says **No matches.** The reader stays on the current page. The PDF file is not changed, and a search that does not jump does not rewrite `library.json`.

If the PDF has no extractable text, such as a scan or an image-only file, the find bar uses the same banner style as read-aloud and says **Text could not be extracted from this PDF.** OCR is not used, and the PDF is not sent anywhere.

Close the find bar with the close button or Escape. That clears the highlight. It does not change the page and does not write the query into the library.

App Sandbox stays on. No network entitlement is used.

### How the library is stored

App Sandbox stays on. Two entitlements make user-selected files work across launches:

- `com.apple.security.files.user-selected.read-only` — read files chosen in the open panel.
- `com.apple.security.files.bookmarks.app-scope` — create and resolve app-scoped security-scoped bookmarks.

Choosing a PDF creates a read-only security-scoped bookmark. The library metadata (display name, that security-scoped bookmark, the date added, the last page read, and named page bookmarks) is written to `library.json` inside the sandbox container:

`~/Library/Containers/app.beastry.pdfreader/Data/Library/Application Support/app.beastry.pdfreader/library.json`

The PDF itself is not copied into the app, and its bytes are not modified. The last page and the named page bookmarks are stored only in `library.json`. After a restart, choosing a library row resolves that security-scoped bookmark and calls `startAccessingSecurityScopedResource()` so the original file can be read again. If the file was moved, the security-scoped bookmark can still resolve. If it cannot, the app reports the error and the row can be removed. Other library rows are left as they are. If macOS marks a security-scoped bookmark stale, the app renews it on the next successful open.

Named page bookmarks are not security-scoped file bookmarks, and they are not the outline stored inside a PDF. That outline, when the PDF has one, is shown on its own and is only read.

## Page bookmarks

With a library PDF open, **Bookmarks** sits beside the page.

1. Go to a page, then choose **Add Bookmark**. The title starts as that page’s number (page 2 starts as “2”). Type a short title instead if you want, then choose **Add**. A blank title is saved as the page number.
2. The bookmark appears in the list for this document. Choose it to jump to that page.
3. Choose **Delete** (the trash button on that bookmark, or **Delete Bookmark** in its menu) to remove it from the list. The PDF file is not changed.
4. Quit the app and launch it again. Open the same document from the library. The bookmarks are still there and still jump to the same pages.
5. Each library document has its own bookmarks. Opening a different document shows only that document’s list.

Removing a document from the library removes its page bookmarks with that row. The PDF file is not deleted and is not modified.

App Sandbox stays on. No network entitlement is used. Adding, jumping to, or deleting a page bookmark only updates `library.json`.

## PDF outline

With a library PDF open, **Outline** sits on the left side of the page. **Bookmarks** stays on the right. They are different lists.

The outline is that PDF’s own table of contents, read with PDFKit (`PDFDocument.outlineRoot` and `PDFOutline`). It is not the named page bookmarks in the library, and those bookmarks are not changed when you open or use the outline.

1. If the PDF has an outline, the entries are listed. When PDFKit provides nested items, they are shown under their parent. Parents start expanded.
2. Choose an entry to jump to the page PDFKit gives for that entry. The jump uses the same page change as **Previous Page**, **Next Page**, and a page bookmark, so the last-read page updates.
3. If an entry has no page PDFKit can resolve, that entry is shown and cannot be chosen. The app does not crash.
4. If the PDF has no outline, the panel says **No Outline**. Reading, the library, the last-read page, and named page bookmarks are unchanged.
5. The app does not edit the outline and does not write the PDF. Outline entries are not copied into named page bookmarks.

App Sandbox stays on. No network entitlement is used. Showing the outline only reads the PDF that is already open.

## Read a PDF aloud

With a PDF already open in the reader, a **Read Aloud** bar sits above the page. The same actions are in the **Read Aloud** menu (⇧⌘R start, ⇧⌘P pause, ⇧⌘. stop). PDF Reader is a provisional name.

1. **Start** begins a new reading with the Mac’s built-in system voice (`AVSpeechSynthesizer`). By default it speaks extractable text from the current page through the later pages. Speech is synthesized on this Mac. The app does not upload the PDF and does not sign in to a cloud text-to-speech service.
2. **Pause** pauses speech. **Start** again resumes from that pause. The current-page default does not restart or replace that paused session.
3. **Stop** stops speech. It does not continue. The next **Start** is a new start and begins at the page currently shown.

Read-aloud uses the text layer PDFKit can already read (`PDFPage.string`, the page attributed string, and the selectable text in the page crop box). A new start reads from the current page onward. It does not run OCR. Starting while the current page is page 1 reads from the beginning of the document and can continue through the rest. While speech is playing, the reader turns to the page being spoken. Pause stays on the page where speech paused. Resume follows later pages. Stop ends automatic turning. A new start still begins at the page then shown and does not jump back to an earlier page.

If the current page and every later page have no extractable text, the bar shows a message and nothing is spoken. A scan or other PDF with no text layer still shows **Text could not be extracted from this PDF.** If earlier pages have selectable text but the current page and the pages after it do not, the bar shows **Text could not be extracted from this page or later pages.** in the same style. OCR is not used, and the PDF is not sent anywhere.

No entitlement was added for speech. App Sandbox stays on, including the existing read-only file access. There is no network entitlement.

## 说明

**暂定名：PDF Reader。** 这只是临时名称。正式产品名和吉祥物都还没有确定，请不要把当前名称或窗口里的文字当成最终品牌。

仓库：[Beastry/pdf-reader](https://github.com/Beastry/pdf-reader)

想法来源：[https://github.com/Beastry/ideas/issues/2](https://github.com/Beastry/ideas/issues/2)

这是一个原生 macOS 应用（Swift / SwiftUI）。它可以打开本地 PDF、显示页面，并把这些文档记在这台 Mac 上的资料库里。从资料库再次打开一份文档时，会回到上次阅读的那一页。这一页记在这台 Mac 的资料库里，不会写进 PDF 文件。打开的 PDF 如果带有可选中文本，**Read Aloud** 会用 Mac 的系统语音朗读。资料库中的文档还可以有带名称的页码书签。这些书签记在这台 Mac 的资料库里，不会写进 PDF 文件。如果打开的 PDF 带有 PDFKit 能读到的大纲，应用会列出这份大纲，并可以跳到某一条对应的页面。大纲只读：不会编辑、不会写回文件，也不会复制成带名称的页码书签。阅读器可以按页码跳到指定页。阅读器也可以在打开的 PDF 里查找可选中文本并跳到匹配处。这一查找不是 OCR，也不会上传 PDF。不会做标注、合并、拆分或编辑，也没有云同步或其他平台版本。

临时 Bundle ID：`app.beastry.pdfreader`。许可证尚未由维护者决定，本仓库没有添加许可证。窗口里的按钮目前是英文。

### 在 Xcode 中构建并运行

需要一台安装了 Xcode 的 Mac（自带 macOS SDK）。部署目标是 macOS 14.0。没有配置签名团队、公证、Sparkle、Homebrew 或发布用 CI。

1. 克隆本仓库，用 Xcode 打开 `PDFReader.xcodeproj`。
2. Scheme 选择 **PDFReader**，运行目标选择 **My Mac**。
3. 不要配置发布签名。如果 Xcode 要求选择 Team，请使用 **Sign to Run Locally**（本地签名以便运行），不要选择 Developer ID、公证描述文件或发布证书。工程里没有开发团队，也没有签名密钥。
4. 选择 **Product → Run**（⌘R）。

### 打开 PDF 并使用资料库

1. 在应用里选择 **Open PDF…**（工具栏、资料库为空时的按钮，或菜单 **File → Open PDF…**，快捷键 ⌘O）。
2. 选择一个或多个本地 PDF。能读开的文件会加入资料库，其中第一个会在阅读区打开。可以滚动阅读，也可以用 **Previous Page** 和 **Next Page**（⌘↑ 和 ⌘↓）翻页。也可以按页码跳到指定页，见下文 **跳转到指定页**。也可以查找可选中文本并跳到匹配处，见下文 **在打开的 PDF 中查找文本**。
3. 加入的文件会出现在 **Library** 列表中。点某一行会再次打开该文档，并回到上次阅读的那一页。每份文档各自记住自己的页码。
4. 退出应用后重新打开。资料库列表还在。点选文档会从那一页再次打开。还没有翻过页的文档（包括刚加入的）仍然从第 1 页打开。

**Remove from Library** 只从列表中移除记录，不会删除磁盘上的文件。

### 跳转到指定页

PDF Reader 仍是暂定名。

PDF 已经打开时，页码栏显示 **Page N of M**。可以选择这一栏上的 **Go to Page…**，或点 **Page N of M**，也可以用菜单 **Go → Go to Page…**（⇧⌘G）。输入页码后选择 **Go**。

页码从 1 开始，与 **Page N of M** 一致。确认后的跳转使用与 **Previous Page**、**Next Page**、页码书签和大纲条目相同的翻页路径，所以上次阅读的页码会记在这台 Mac 的资料库里。PDF 文件不会被修改。

非法输入会被拒绝。阅读器留在当前页，面板上会给出说明：

- 空白：请输入从 1 到总页数之间的页码。
- 字母、小数、正负号，或其他不是整数的内容：请输入从 1 到总页数之间的整数页码，只使用数字。
- 0，或超过最后一页的数字：这一页不在这份 PDF 里。请输入从 1 到总页数之间的页码。

整数前后的空格会被忽略（`4` 和 ` 4 ` 是同一页）。这些输入不会让应用崩溃。

### 在打开的 PDF 中查找文本

PDF Reader 仍是暂定名。

PDF 已经打开时，可以选择工具栏上的 **Find…**，或菜单 **Find → Find…**（⌘F）。输入文字后选择 **Find**，或在输入框里按 Return。

查找只用 PDFKit 已经能读到的文本层（`PDFDocument.findString`）。不会做 OCR，不会上传 PDF，也不会写入 PDF。查询词不会写入 `library.json`。

匹配方式：

- 查询词前后的空格会被忽略。去掉空格后如果为空，则不会搜索，页面也不改变。
- 不区分大小写（只传入 `NSString.CompareOptions.caseInsensitive`）。`PDF` 可以匹配 `pdf`。
- 按 PDFKit `findString` 的子串查找，不是整词，也不是正则表达式。
- 本应用不传入 `.literal`、`.diacriticInsensitive`、`.widthInsensitive` 或 `.backwards`，也不再做自己的大小写、变音符号、全角半角或区域折叠。变音符号和全角字符以 PDFKit 在不区分大小写的 `findString` 下的结果为准。该调用返回的匹配即算命中。

PDFKit 至少返回一处匹配时，阅读器显示 `findString` 返回顺序中的第一处，并用 PDFKit 的选区标出。翻页使用与 **Previous Page**、**Next Page**、页码书签、大纲条目、**Go to Page** 和朗读跟随相同的路径，所以上次阅读的页码会记在这台 Mac 的资料库里。

**Find Next**（⌘G）和 **Find Previous**（⌥⌘G）在这些匹配之间移动，到头后会绕回。同一段文字再次选择 **Find** 也会移到下一处。**Find Previous** 使用 ⌥⌘G，是因为 **Go to Page** 已经使用 ⇧⌘G。匹配就在当前页时，不会改写 `library.json`。如果这段查询还没有匹配结果，**Find**、**Find Next** 和 **Find Previous** 都从第一处匹配开始。

如果没有匹配，查找栏显示 **No matches.**（无匹配）。阅读器留在当前页。PDF 文件不会改变。没有发生跳转的查找不会改写 `library.json`。

如果 PDF 没有可抽取文本（例如扫描件或纯图片），查找栏会用与朗读相同的横幅样式显示 **Text could not be extracted from this PDF.**（无法提取文本）。不会做 OCR，也不会把 PDF 发送到别处。

用关闭按钮或 Escape 关掉查找栏会清掉选区高亮。不会改当前页，也不会把查询词写入资料库。

App Sandbox 保持开启。不使用网络权限。

### 资料库如何保存

App Sandbox 保持开启。这两个权限让用户选中的文件在下次启动后仍可读取：

- `com.apple.security.files.user-selected.read-only`：读取在打开面板里选中的文件。
- `com.apple.security.files.bookmarks.app-scope`：创建并解析 app 范围的安全范围书签。

选择 PDF 时会生成只读的安全范围书签。资料库元数据（显示名、这份安全范围书签、加入日期、上次阅读的页码，以及带名称的页码书签）写在沙盒容器内的 `library.json`：

`~/Library/Containers/app.beastry.pdfreader/Data/Library/Application Support/app.beastry.pdfreader/library.json`

PDF 本身不会被复制进应用，文件字节也不会被修改。上次阅读的页码和带名称的页码书签只写在 `library.json` 里。重启之后，点选资料库中的一行会解析这份安全范围书签并调用 `startAccessingSecurityScopedResource()`，从而再次读取原来的文件。文件被移动时，安全范围书签仍可能解析成功。如果解析失败，应用会提示错误，该行可以移除，其他资料库记录保持不变。如果系统把安全范围书签标为过期，下次成功打开时会更新它。

带名称的页码书签不是安全范围文件书签，也不是 PDF 文件内部的大纲。PDF 自带的大纲如果存在，会单独显示，并且只读。

### 页码书签

资料库中的 PDF 已经打开时，页面旁边有 **Bookmarks**（书签）一栏。

1. 翻到某一页，然后选择 **Add Bookmark**。标题一开始是这一页的页码（第 2 页一开始是 “2”）。可以改成一个短标题，然后选择 **Add**。标题留空时，会保存为页码。
2. 书签出现在这份文档的列表里。点选即可跳到那一页。
3. 选择 **Delete**（这条书签上的垃圾桶按钮，或菜单里的 **Delete Bookmark**）即可从列表中去掉它。PDF 文件不会改变。
4. 退出应用后重新打开，再从资料库打开同一份文档。书签还在，并且仍然跳到原来的页。
5. 每份资料库文档有自己的书签。打开另一份文档时，只显示那一份的列表。

从资料库移除一份文档时，这一行上的页码书签会一起去掉。PDF 文件不会被删除，也不会被修改。

App Sandbox 保持开启。不使用网络权限。添加、跳转到或删除页码书签只更新 `library.json`。

### PDF 大纲

资料库中的 PDF 已经打开时，页面左侧是 **Outline**（大纲），右侧仍是 **Bookmarks**（书签）。这是两份不同的列表。

大纲是这份 PDF 自己的目录，用 PDFKit 读取（`PDFDocument.outlineRoot` 和 `PDFOutline`）。它不是资料库里带名称的页码书签。打开或使用大纲时，那些页码书签不会被修改。

1. 如果 PDF 带有大纲，会列出条目。PDFKit 如果提供了下级条目，会显示在父条目下面。父条目一开始是展开的。
2. 点选一条，会跳到 PDFKit 为该条目给出的页面。跳转使用与 **Previous Page**、**Next Page** 和页码书签相同的翻页路径，所以上次阅读的页码会一起更新。
3. 如果某条没有 PDFKit 能解析到的页面，这一条仍会显示，但不能点选跳转。应用不会因此崩溃。
4. 如果 PDF 没有大纲，这一栏显示 **No Outline**（无大纲）。阅读、资料库、上次阅读页码和带名称的页码书签都不受影响。
5. 应用不会编辑大纲，也不会写入 PDF。大纲条目不会复制成带名称的页码书签。

App Sandbox 保持开启。不使用网络权限。显示大纲只读取已经打开的那份 PDF。

### 朗读已打开的 PDF

阅读区已经打开一份 PDF 时，页面上方有 **Read Aloud**（朗读）一栏。菜单 **Read Aloud** 里也有同样的三项（⇧⌘R 开始，⇧⌘P 暂停，⇧⌘. 停止）。PDF Reader 仍是暂定名。

1. **Start** 开始一次新的朗读，使用 Mac 自带的系统语音（`AVSpeechSynthesizer`）。默认从当前页起，朗读这一页以及后面各页的可抽取文本。语音在本机合成。应用不会上传 PDF，也不需要登录云端语音服务。
2. **Pause** 暂停。再次按 **Start** 从暂停处继续。从当前页起读的默认行为不会把这次暂停打乱，也不会从当前页重新开始。
3. **Stop** 停止。停止后不会继续出声。下一次 **Start** 是新的开始，从当时显示的那一页读起。

朗读使用 PDFKit 已经能读到的文本层（`PDFPage.string`、页面的属性字符串，以及页面裁剪框里的可选中文本）。新的开始默认从当前页起读。不会做 OCR。当前页是第 1 页时，从文档开头朗读，并可以继续读后面的页。朗读进行中，阅读器会翻到正在朗读的那一页。暂停时页面留在暂停处。继续后会跟随后面的页。停止后不再自动翻页。新的开始仍从当时显示的那一页读起，不会为了跟上而跳回更早的页。

如果当前页以及之后的每一页都没有可抽取文本，这一栏会显示说明，并且不会出声。没有文本层的扫描件或其他 PDF 仍显示 **Text could not be extracted from this PDF.**（无法提取文本）。如果前面的页有可选中文本，但从当前页起没有，这一栏会以同样的样式显示 **Text could not be extracted from this page or later pages.**（这一页及之后的页面无法提取文本）。不会做 OCR，也不会把 PDF 发送到别处。

朗读没有新增权限。App Sandbox 保持开启，原有的只读文件访问不变。没有网络权限。
