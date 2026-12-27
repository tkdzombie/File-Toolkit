import Foundation

enum IntegerInputTests {
    static func run() throws {
        var draft=IntegerDraft()
        var kb=5000
        try expect(draft.display(kb)=="5000","新打开的文档使用已有设置")
        for value in ["","0","-1","１．２","5000kb","500 0","1,234","1.5","1e3","  \n","oops",String(repeating:"9",count:256)] {
            kb=draft.change(value)
            try expect(kb<0 && draft.display(kb)==value,"无效体积不能沿用旧值或被看作取消上限")
            var settings=ExportOptions()
            settings.pdfLimitKB=kb
            settings.compression=3
            settings.splitLimitKB=kb
            settings.splitMode = .bytes
            settings.slim.limitKB=kb
            settings.photo.limitKB=kb
            try expect(!settings.compressionValid && !settings.photo.valid && !settings.slim.valid,"错误上限应阻止任务")
            for tool:Tool in [.officeSlim,.compress,.resize,.split] {
                try expect(DragPreset.capture(tool,settings)==nil,"错误上限不能存为默认值")
            }
        }
        kb=draft.change(" ００２０００ ")
        try expect(kb==2000 && draft.display(kb)==" ００２０００ ","接受中文输入法的数字")
        try expect(draft.display(1000)=="1000","点击 1 MB 按钮必须同步显示")
        draft.sync(1000)
        try expect(draft.display(2000)=="2000","点预设后旧的输入草稿不会恢复")
        try expect(draft.change("0",allowZero:true)==0 && draft.change("-3",allowZero:true)<0,"页码允许从零开始")
        var mark=MarkOptions()
        mark.numbered=true
        mark.header="章"
        mark.firstNumber=draft.change("oops",allowZero:true)
        try expect(!mark.usable,"无效起始页码不允许连同页眉导出")
        mark.firstNumber=1_000_000
        try expect(!mark.usable,"超出页码范围不应悄悄改成 999999")
        mark.firstNumber=0
        try expect(mark.usable && mark.number(at:1,total:2).hasPrefix("0"),"允许页码从零开始")
        kb=draft.change("020")
        try expect(kb==20 && draft.display(kb)=="020","输入中不强制格式化或移动光标")
        try expect(draft.change("1000000")==1_000_000 && draft.change("1000001")==1_000_001,"范围由工具自身检查")
        try expect(draft.change(String(Int.max))<0,"超大数字应避免后续计算溢出")
        print("OK  invalid input never reuses prior limits, full-width digits, preset buttons, empty and overflow")
    }
}
