// The TV's status as the app reads it (TVApp/Sources/TVShared.swift, TVStatus.read), case by case:
//   swiftc -swift-version 5 -parse-as-library TVApp/Sources/TVShared.swift ci/status-tests.swift -o /tmp/status-tests && /tmp/status-tests
// One odd part of the Mac's answer leaves that part out; it never costs the whole reading.
import Foundation

var n = 0, bad = 0
func check(_ what: String, _ ok: Bool) { n += 1; if !ok { bad += 1 }; print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
func read(_ j: String) -> TVStatus? { TVStatus.read(Data(j.utf8)) }

@main struct Tests {
    static func main() {
        let song = #""music":{"title":"Song","artist":"A","album":"B","art":"","playing":true,"position":1000,"duration":200000,"sampledAt":1}"#
        let film = #""session":{"pkg":"com.stremio.one","playing":true,"description":["Heat"],"position":5000,"duration":10200000}"#
        let apps = #""apps":[{"pkg":"com.stremio.one","name":"Stremio","hasIcon":true,"wide":true}]"#
        let base = #""online":true,"screen":"on","app":"com.stremio.one","volume":7,"volumeMax":15"#
        print("a whole answer")
        let whole = read("{\(base),\(song),\(film),\(apps),\"airplay\":{\"active\":false},\"cec\":{\"enabled\":true,\"tv\":\"on\"}}")
        check("everything read", whole?.music?.title == "Song" && whole?.session?.description == ["Heat"] && whole?.apps?.count == 1 && whole?.volume == 7 && whole?.cec?.tv == "on")
        check("the same as the plain decoder gives", whole == (try? JSONDecoder().decode(TVStatus.self, from: Data("{\(base),\(song),\(film),\(apps),\"airplay\":{\"active\":false},\"cec\":{\"enabled\":true,\"tv\":\"on\"}}".utf8))))
        check("the TV not there", read(#"{"online":false}"#)?.online == false)
        print("one odd part")
        // A song with no title (Mint's session with nothing in it): the film and the volume still read.
        let noTitle = read("{\(base),\"music\":{\"artist\":\"A\",\"album\":\"\",\"art\":\"\",\"playing\":false,\"position\":0,\"duration\":0,\"sampledAt\":0},\(film),\(apps)}")
        check("a song without a title: left out, the rest read", noTitle != nil && noTitle?.music == nil && noTitle?.session?.playing == true && noTitle?.volume == 7 && noTitle?.apps?.count == 1)
        let oddSession = read("{\(base),\(song),\"session\":{\"pkg\":\"com.stremio.one\",\"playing\":true,\"description\":[\"Heat\"],\"season\":\"one\"}}")
        check("a session with a word for a number: left out, the song read", oddSession != nil && oddSession?.session == nil && oddSession?.music?.playing == true)
        let oddApp = read("{\(base),\(song),\"apps\":[{\"pkg\":\"a.b\",\"name\":\"B\"}]}")
        check("an app without its icon's word: no apps, the rest read", oddApp != nil && oddApp?.apps == nil && oddApp?.music != nil)
        let two = read("{\(base),\"music\":{},\"cec\":{\"tv\":\"on\"},\(film)}")
        check("two odd parts: both out, the film read", two != nil && two?.music == nil && two?.cec == nil && two?.session?.description == ["Heat"])
        check("a part that is null is nothing odd", read("{\(base),\"music\":null,\(film)}")?.session != nil)
        print("an odd plain field")
        let oddVolume = read(#"{"online":true,"screen":"asleep","app":"x","volume":"loud"}"#)
        check("whether it is there, awake, and what is in front are kept", oddVolume?.online == true && oddVolume?.screen == "asleep" && oddVolume?.app == "x" && oddVolume?.volume == nil)
        print("no reading")
        check("nothing that says whether the TV is there", read("{}") == nil && read("null") == nil && read("[]") == nil && read("<html>502</html>") == nil && read(#"{"online":"yes"}"#) == nil)
        print("\(n - bad) of \(n) passed"); exit(bad == 0 ? 0 : 1)
    }
}
