import Foundation
import Testing
@testable import BonairTV

private let m: Int64 = 60_000
private let base: Int64 = 1_730_973_600_000 // 2024-11-07T10:00:00Z, a 30-minute boundary
private let span: Int64 = 150 * m // 5 slots of 30 minutes
private let maxStart = base + 36 * 60 * m - span

private func p(_ from: Int64, _ to: Int64, _ title: String = "") -> Programme {
    Programme(epgId: "a", start: base + from * m, end: base + to * m, title: title, description: "")
}

private let p1 = p(0, 60, "P1")
private let p2 = p(60, 210, "P2")
private let p3 = p(210, 240, "P3")

@Test func cellAtGapsAndProgrammes() {
    #expect(cellAt([p1, p2, p3], base + 30 * m) == Cell(start: p1.start, end: p1.end, p: p1))
    #expect(cellAt([p1, p3], base + 90 * m) == Cell(start: p1.end, end: p3.start, p: nil)) // gap between two
    #expect(cellAt([p1], base + 90 * m) == Cell(start: p1.end, end: .max, p: nil)) // after the last
    #expect(cellAt([p3], base) == Cell(start: .min, end: p3.start, p: nil)) // before the first
}

@Test func rowCellsClipsAndFillsGaps() {
    #expect(rowCells([p1, p2, p3], base, base + span) == [Cell(start: p1.start, end: p1.end, p: p1), Cell(start: p2.start, end: p2.end, p: p2)])
    #expect(rowCells([p2], base, base + span) == [Cell(start: base, end: p2.start, p: nil), Cell(start: p2.start, end: p2.end, p: p2)])
    #expect(rowCells([], base, base + span) == [Cell(start: base, end: .max, p: nil)])
}

@Test func gridRightSteps() {
    let progs = [p1, p2, p3]
    // In P1: the next block is on screen, so focus moves to its start and the window stays.
    #expect(gridRight(progs: progs, focusTime: base + 10 * m, windowStart: base, base: base, maxStart: maxStart)! == (base + 60 * m, base))
    // In P2, which runs past the window: the window scrolls 30 min and focus stays in P2.
    #expect(gridRight(progs: progs, focusTime: base + 70 * m, windowStart: base, base: base, maxStart: maxStart)! == (base + 60 * m, base + 30 * m))
    // At the far end of the guide: nothing to do.
    #expect(gridRight(progs: [], focusTime: maxStart, windowStart: maxStart, base: base, maxStart: maxStart) == nil)
}

@Test func gridLeftToRail() {
    let progs = [p1, p2, p3]
    // First block at the start of the guide: nil means "go to the rail".
    #expect(gridLeft(progs: progs, focusTime: base, windowStart: base, base: base, maxStart: maxStart) == nil)
    #expect(gridLeft(progs: progs, focusTime: base + 70 * m, windowStart: base, base: base, maxStart: maxStart)! == (p1.start, base))
    // A block that starts at the window's left edge scrolls the window back and focuses the block before it.
    #expect(gridLeft(progs: progs, focusTime: base + 70 * m, windowStart: base + 60 * m, base: base, maxStart: maxStart)! == (base + 30 * m, base + 30 * m))
}

@Test func showTimeLabels() {
    let cal = Calendar.current
    let day0 = cal.startOfDay(for: Date(timeIntervalSince1970: 1_730_980_800))
    func at(_ day: Int, _ h: Int, _ min: Int = 0) -> Int64 {
        let d = cal.date(byAdding: .day, value: day, to: day0)!
        return Int64(cal.date(bySettingHour: h, minute: min, second: 0, of: d)!.timeIntervalSince1970 * 1000)
    }
    func prog(_ s: Int64, _ e: Int64) -> Programme { Programme(epgId: "a", start: s, end: e, title: "", description: "") }
    func range(_ s: Int64, _ e: Int64) -> String { "\(hhmm(s))–\(hhmm(e))" }
    let now = at(0, 12)
    #expect(showTime(prog(at(0, 11), at(0, 13, 30)), now: now) == "On now · " + range(at(0, 11), at(0, 13, 30)))
    #expect(showTime(prog(at(0, 13, 30), at(0, 14)), now: now) == "Today " + range(at(0, 13, 30), at(0, 14)))
    #expect(showTime(prog(at(1, 13), at(1, 15, 30)), now: now) == "Tomorrow " + range(at(1, 13), at(1, 15, 30)))
    #expect(showTime(prog(at(3, 13), at(3, 15, 30)), now: now) == dayLabel(at(3, 13)) + " " + range(at(3, 13), at(3, 15, 30)))
}
