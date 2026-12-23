import Foundation

// STAND-INS, to be deleted at the merge: the open builder's LFMHistory.swift / LFMHistoryFile.swift bring the real ones under
// the same names and shapes (rot-open-1223b). They let this branch compile on its own.
//
// "Not known yet" as against "none" (run 185, finding 8a and Opus 1: Charts said "Nothing played in this stretch. 0 plays"
// and the library "0 artists, 0 albums, 0 songs" for whole launches, because a question the history's file refused came
// back as no rows). `known` gives nil when the file did not answer: a page then goes on saying it is being worked out and
// asks again; it never says 0 or "nothing", and never keeps the nil. `knows(from:)` says whether his plays have been read
// back as far as a moment at all.
extension HistoryDB {
    func known<T>(_ ask: (isolated HistoryDB) -> T) -> T? { ask(self) }
}
extension HistorySync {
    func knows(from: Int) -> Bool { complete || coveredFrom <= from }
}
