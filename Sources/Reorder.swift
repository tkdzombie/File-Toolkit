import SwiftUI

/// Internal moves are local gestures. They never put page identifiers on
/// the drag pasteboard or compete with incoming file URLs from Finder.
struct OrderGrid {
    enum Style { case office, rail, board }
    var rows=[UUID:CGRect]()
    var viewport=CGSize.zero

    func start(at p:CGPoint,style:Style) -> UUID? {
        guard let id=hit(p),let frame=rows[id],frame.contains(p) else { return nil }
        if style == .office && p.x>=frame.maxX-109 { return nil }
        if style == .board && p.x<frame.minX+32 && p.y<frame.minY+32 { return nil }
        return id
    }
    func hit(_ p:CGPoint) -> UUID? {
        guard CGRect(origin:.zero,size:viewport).contains(p) else { return nil }
        var best:UUID?,distance=CGFloat.infinity
        for (id,frame) in rows where frame.insetBy(dx:-7,dy:-7).contains(p) {
            let d=abs(frame.midX-p.x)+abs(frame.midY-p.y)
            if d<distance { best=id; distance=d }
        }
        return best
    }
    func scroll(_ p:CGPoint) -> CGFloat {
        guard CGRect(origin:.zero,size:viewport).contains(p) else { return 0 }
        let edge=min(38,viewport.height*0.18)
        let leading=p.y, trailing=viewport.height-p.y
        if leading<edge { return -(5+(edge-leading)/3) }
        if trailing<edge { return 5+(edge-trailing)/3 }
        return 0
    }
}

private struct OrderFrames:PreferenceKey {
    static let defaultValue=[UUID:CGRect]()
    static func reduce(value:inout [UUID:CGRect],nextValue:()->[UUID:CGRect]) {
        value.merge(nextValue()) { _,new in new }
    }
}

extension View {
    func orderItem(_ id:UUID) -> some View {
        background {
            GeometryReader { box in
                Color.clear.preference(key:OrderFrames.self,value:[id:box.frame(in:.named("localOrdering"))])
            }
        }
    }
    func ordering(_ style:OrderGrid.Style,enabled:Bool=true,move:@escaping (UUID,UUID)->Void) -> some View {
        modifier(OrderArea(style:style,enabled:enabled,move:move))
    }
}

private struct OrderArea:ViewModifier {
    let style:OrderGrid.Style
    let enabled:Bool
    let move:(UUID,UUID)->Void
    struct Drag { var id:UUID; var point:CGPoint }
    // Changes to the scroll offset don't invalidate all the page previews.
    final class Track {
        var grid=OrderGrid()
        var offset:CGFloat=0,limit:CGFloat=0
    }
    @LocalState private var track=Track()
    @LocalState private var position=ScrollPosition(edge:.top)
    @LocalState private var drag:Drag?
    @LocalState private var destination:CGRect?
    @GestureState private var held=false

    private func updateTarget() {
        if let drag,let id=track.grid.hit(drag.point),id != drag.id {
            destination=track.grid.rows[id]
        } else if destination != nil { destination=nil }
    }
    private func clear() { drag=nil; destination=nil }
    private var direction:Int {
        guard let drag else { return 0 }
        let v=track.grid.scroll(drag.point)
        return v==0 ? 0 : (v>0 ? 1:-1)
    }

    func body(content:Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for:CGSize.self) { geo in
                CGSize(width:geo.contentOffset.y,height:max(0,geo.contentSize.height-geo.containerSize.height))
            } action: { _,offset in
                track.offset=offset.width
                track.limit=offset.height
            }
            .coordinateSpace(name:"localOrdering")
            .onGeometryChange(for:CGSize.self) { $0.size } action: { track.grid.viewport=$0 }
            .onPreferenceChange(OrderFrames.self) { frames in
                track.grid.rows=frames
                if drag != nil { updateTarget() }
            }
            .simultaneousGesture(DragGesture(minimumDistance:5,coordinateSpace:.named("localOrdering"))
                .updating($held) { _,value,_ in value=true }
                .onChanged { event in
                    guard enabled,let id=drag?.id ?? track.grid.start(at:event.startLocation,style:style) else { return }
                    drag=Drag(id:id,point:event.location)
                    updateTarget()
                }
                .onEnded { event in
                    defer { clear() }
                    guard enabled,let source=drag?.id,let target=track.grid.hit(event.location),target != source else { return }
                    move(source,target)
                })
            .onChange(of:held) { _,down in if !down { clear() } }
            .onChange(of:enabled) { _,active in if !active { clear() } }
            .overlay(alignment:.topLeading) {
                if let drag {
                    ZStack(alignment:.topLeading) {
                        if let frame=destination {
                            RoundedRectangle(cornerRadius:10).strokeBorder(Color.linkInk,lineWidth:2.5)
                                .background(Color.linkInk.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                                .frame(width:frame.width,height:frame.height)
                                .position(x:frame.midX,y:frame.midY)
                        }
                        Image(systemName:style == .board ? "arrow.up.and.down.and.arrow.left.and.right":"arrow.up.and.down")
                            .font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                            .frame(width:26,height:26).background(Color.brand,in:Circle()).shadow(radius:2,y:1)
                            .position(x:drag.point.x+15,y:drag.point.y+14)
                    }.clipped().allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .task(id:direction) {
                guard direction != 0 else { return }
                do {
                    try await Task.sleep(for:.milliseconds(180))
                    while let drag,!Task.isCancelled {
                        let delta=track.grid.scroll(drag.point)
                        let y=min(track.limit,max(0,track.offset+delta))
                        guard delta != 0,abs(y-track.offset)>0.1 else { return }
                        position.scrollTo(y:y)
                        try await Task.sleep(for:.milliseconds(30))
                    }
                } catch { return }
            }
    }
}
