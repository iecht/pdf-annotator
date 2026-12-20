import AppKit

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = m
            main.addItem(holder)
            return m
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let sep = { NSMenuItem.separator() }

        _ = menu(L("PDF 标注"), [
            item(L("关于 PDF 标注"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))), sep(),
            item(L("设置…"), #selector(AppDelegate.showSettings(_:)), ","),
            item(L("打开备份文件夹"), #selector(AppDelegate.openBackups(_:))), sep(),
            item(L("隐藏 PDF 标注"), #selector(NSApplication.hide(_:)), "h"),
            item(L("隐藏其他"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item(L("全部显示"), #selector(NSApplication.unhideAllApplications(_:))), sep(),
            item(L("退出 PDF 标注"), #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recent = NSMenuItem(title: L("打开最近使用"), action: nil, keyEquivalent: "")
        recent.submenu = NSMenu(title: L("打开最近使用"))
        recent.submenu!.addItem(item(L("清除菜单"), #selector(NSDocumentController.clearRecentDocuments(_:))))
        _ = menu(L("文件"), [
            item(L("打开…"), #selector(NSDocumentController.openDocument(_:)), "o"), recent, sep(),
            item(L("关闭"), #selector(NSWindow.performClose(_:)), "w"),
            item(L("存储"), #selector(NSDocument.save(_:)), "s"),
            item(L("存储为…"), #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]),
            item(L("复原到已存储版本"), #selector(NSDocument.revertToSaved(_:))), sep(),
            item(L("打印…"), #selector(NSDocument.printDocument(_:)), "p"),
        ])

        _ = menu(L("编辑"), [
            item(L("撤销"), Selector(("undo:")), "z"),
            item(L("重做"), Selector(("redo:")), "z", [.command, .shift]), sep(),
            item(L("剪切"), #selector(NSText.cut(_:)), "x"),
            item(L("拷贝"), #selector(NSText.copy(_:)), "c"),
            item(L("粘贴"), #selector(NSText.paste(_:)), "v"),
            item(L("全选"), #selector(NSText.selectAll(_:)), "a"), sep(),
            item(L("查找…"), #selector(ReaderController.focusSearch(_:)), "f"),
            item(L("查找下一个"), #selector(ReaderController.findNext(_:)), "g"),
            item(L("查找上一个"), #selector(ReaderController.findPrevious(_:)), "g", [.command, .shift]),
        ])

        _ = menu(L("标注"), [
            item(L("高亮所选文字"), #selector(ReaderController.highlightSelection(_:)), "h", [.command, .control]),
            item(L("下划线"), #selector(ReaderController.underlineSelection(_:)), "u", [.command, .control]),
            item(L("删除线"), #selector(ReaderController.strikeSelection(_:)), "x", [.command, .control]), sep(),
            item(L("选取工具"), #selector(ReaderController.useSelect(_:)), "1"),
            item(L("荧光笔工具"), #selector(ReaderController.useHighlighter(_:)), "2"),
            item(L("批注工具"), #selector(ReaderController.useNote(_:)), "3"),
            item(L("形状工具"), #selector(ReaderController.useInk(_:)), "4"), sep(),
            item(L("删除所选标注"), #selector(ReaderController.deleteAnnotation(_:)), "\u{8}"),
        ])

        let recognition = NSMenuItem(title: L("文字识别"), action: nil, keyEquivalent: "")
        recognition.submenu = NSMenu(title: L("文字识别"))
        [
            item(L("识别本页文字"), #selector(ReaderController.recognizePage(_:))),
            item(L("识别全部页面文字"), #selector(ReaderController.recognizeAll(_:))),
            item(L("停止识别"), #selector(ReaderController.cancelRecognition(_:))), sep(),
            item(L("显示本页文字"), #selector(ReaderController.togglePageText(_:)), "t", [.command, .option]),
            item(L("导出全部文字为 Markdown…"), #selector(ReaderController.exportText(_:))),
        ].forEach(recognition.submenu!.addItem)
        _ = menu(L("插件"), [
            recognition, sep(),
            item(L("管理插件…"), #selector(AppDelegate.showPlugins(_:))),
        ])

        _ = menu(L("显示"), [
            item(L("隐藏边栏"), #selector(ReaderController.toggleSide(_:)), "1", [.command, .option]),
            item(L("缩略图"), #selector(ReaderController.showThumbnails(_:)), "2", [.command, .option]),
            item(L("目录"), #selector(ReaderController.showContents(_:)), "3", [.command, .option]),
            item(L("高亮与批注"), #selector(ReaderController.showMarks(_:)), "4", [.command, .option]), sep(),
            item(L("连续滚动"), #selector(ReaderController.continuousScroll(_:))),
            item(L("单页"), #selector(ReaderController.singlePage(_:))),
            item(L("双页"), #selector(ReaderController.twoPages(_:))), sep(),
            item(L("向左旋转"), #selector(ReaderController.rotateLeft(_:)), "l"),
            item(L("向右旋转"), #selector(ReaderController.rotateRight(_:)), "r"),
            item(L("所有页面向左旋转"), #selector(ReaderController.rotateAllLeft(_:)), "l", [.command, .option]),
            item(L("所有页面向右旋转"), #selector(ReaderController.rotateAllRight(_:)), "r", [.command, .option]),
            item(L("校正本页歪斜"), #selector(ReaderController.straightenPage(_:))),
            item(L("校正全部页面歪斜"), #selector(ReaderController.straightenAll(_:))), sep(),
            item(L("实际大小"), #selector(ReaderController.actualSize(_:)), "0"),
            item(L("放大"), #selector(ReaderController.zoomIn(_:)), "+"),
            item(L("缩小"), #selector(ReaderController.zoomOut(_:)), "-"),
            item(L("适合窗口"), #selector(ReaderController.zoomToFit(_:)), "9"), sep(),
            item(L("进入全屏幕"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        NSApp.windowsMenu = menu(L("窗口"), [
            item(L("最小化"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(L("缩放"), #selector(NSWindow.performZoom(_:))),
        ])
        return main
    }
}
