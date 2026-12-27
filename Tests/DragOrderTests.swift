import Foundation

enum DragOrderTests {
    static func run() throws {
        let a=UUID(), b=UUID(), c=UUID()
        var grid=OrderGrid(rows:[a:CGRect(x:12,y:10,width:320,height:68),
                                 b:CGRect(x:12,y:88,width:320,height:68),
                                 c:CGRect(x:12,y:166,width:320,height:68)],
                           viewport:CGSize(width:360,height:205))
        try expect(grid.start(at:CGPoint(x:30,y:32),style:.office)==a,"整行可拖")
        try expect(grid.start(at:CGPoint(x:299,y:32),style:.office)==nil,"操作按钮不触发拖动")
        try expect(grid.hit(CGPoint(x:56,y:83)) != nil,"卡片缝隙仍可放下")
        try expect(grid.hit(CGPoint(x:96,y:190))==c,"拖到最后一份")
        try expect(grid.hit(CGPoint(x:96,y:211))==nil,"越过滚动区域取消")
        try expect(grid.scroll(CGPoint(x:56,y:204))>0 && grid.scroll(CGPoint(x:56,y:0))<0 &&
                   grid.scroll(CGPoint(x:56,y:152))==0 && grid.scroll(CGPoint(x:415,y:204))==0,
                   "只在视口边缘滚动")
        grid.rows=[a:CGRect(x:16,y:-20,width:110,height:142),
                   b:CGRect(x:138,y:-20,width:110,height:142),
                   c:CGRect(x:16,y:135,width:110,height:142)]
        try expect(grid.start(at:CGPoint(x:22,y:141),style:.board)==nil,"勾选按钮排除")
        try expect(grid.start(at:CGPoint(x:22,y:141),style:.rail)==c,"列表可从左上角拖动")
        try expect(grid.hit(CGPoint(x:119,y:54))==a && grid.hit(CGPoint(x:153,y:51))==b,"网格跨列")
        print("OK  drag hit testing, button exclusions, gaps, grid columns, visible bounds and edge scrolling")
    }
}
