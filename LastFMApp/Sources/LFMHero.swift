import SwiftUI

// Open flat, Start's first section drawn as one Windows 8.1 tile the screen's full height (ImageAndText: the picture above,
// the words right under it on a solid ground). Nothing here knows the app: the pictures, the colours and the type are handed
// in, so the same panel is drawn by the app and by the pictures made of it on a Mac.
//
// With the artist's photo: the photo sharp from the top of the screen down to the third row of tiles' top edge, evenly
// darkened only as far as the white title over it needs. With no photo: the cover whole and square, the panel's full width,
// its top on the first row of tiles, and the rest of the panel flat in the words' ground. No blur, no ramp, no small cover.
// The words, on one left edge with the title: the state (11 pt, quiet), the song (20 pt Light, up to three lines 32 apart),
// the artist (11 pt), the album (11 pt, quiet); Windows 8.1's sizes, 1 pt = 1.333 px. Nothing is shrunk to fit: a line too
// long is cut. They hang from the picture (HeroRule.frame), so the song's first line stands in one place whatever its length.
struct HeroPlace {
    // A 768th of the screen's height, the panel's size, the left edge of its words (and the title's), the first row of
    // tiles' top, a tile's side and the gap between two (as they are at rest), and a bar across the foot, if one is up.
    var u: CGFloat
    var size: CGSize
    var edge: CGFloat
    var rowTop: CGFloat
    var tile: CGFloat
    var gap: CGFloat
    var bar: CGFloat = 0
    func frame(photo: Bool) -> HeroRule.Frame {
        HeroRule.frame(width: Double(size.width), height: Double(size.height), u: Double(u), edge: Double(edge), rowTop: Double(rowTop),
                       tile: Double(tile), gap: Double(gap), photo: photo, bar: Double(bar))
    }
}
struct HeroWords: Equatable {
    var state: String
    var song: String
    var artist: String
    var album: String
}
struct HeroPanel<Photo: View, Cover: View>: View {
    let place: HeroPlace
    let words: HeroWords?
    // The words' ground (under a cover, the whole panel's), how white its two quiet lines are on it, and how far the photo
    // is darkened.
    let ground: Color
    var quiet: Double = 0.6
    var dim: Double = 0
    let light: (CGFloat) -> Font
    let regular: (CGFloat) -> Font
    // One of the two, or neither (nothing was ever played: the ground alone).
    var photo: Photo?
    var cover: Cover?
    var body: some View {
        let p = place, u = p.u, f = p.frame(photo: photo != nil)
        ZStack(alignment: .topLeading) {
            ground
            if let photo {
                photo.frame(width: p.size.width, height: CGFloat(f.foot)).clipped()
                    .overlay { Color.black.opacity(dim) }
            } else if let cover {
                cover.frame(width: CGFloat(f.side), height: CGFloat(f.side)).clipped().offset(x: CGFloat(f.x), y: p.rowTop)
            }
            if let w = words {
                VStack(alignment: .leading, spacing: 0) {
                    Text(w.state).font(regular(14.67 * u)).foregroundStyle(.white.opacity(quiet)).lineLimit(1)
                        .lineHeight(.exact(points: 20 * u))
                    Text(w.song).font(light(26.67 * u)).foregroundStyle(.white).lineLimit(3).truncationMode(.tail)
                        .lineHeight(.exact(points: 32 * u)).fixedSize(horizontal: false, vertical: true)
                    Text(w.artist).font(regular(14.67 * u)).foregroundStyle(.white).lineLimit(1)
                        .lineHeight(.exact(points: 20 * u)).padding(.top, 4 * u)
                    if !w.album.isEmpty {
                        Text(w.album).font(regular(14.67 * u)).foregroundStyle(.white.opacity(quiet)).lineLimit(1)
                            .lineHeight(.exact(points: 20 * u))
                    }
                }
                .padding(.leading, p.edge).padding(.trailing, 20 * u)
                .frame(width: p.size.width, alignment: .leading)
                .offset(y: CGFloat(f.words))
            }
        }
        .frame(width: p.size.width, height: p.size.height, alignment: .topLeading)
        .clipped()
    }
}
