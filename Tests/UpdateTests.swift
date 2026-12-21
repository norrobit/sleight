import Foundation
import Testing

// Automatic updates (decisions U1–U5): the texts and the rule for the one-time question.

@Suite("Updates")
struct UpdateTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func text(_ status: UpdateStatus) -> String {
        UpdateText.settings(status, now: date(21, 20), calendar: calendar, locale: Locale(identifier: "en_GB"))
    }

    @Test func menuLineNamesTheVersion() {
        #expect(UpdateText.menuTitle(version: "0.2.0") == "Update Available: 0.2.0…")
    }

    @Test func settingsSaysWhenItLastChecked() {
        #expect(text(.upToDate(checked: date(21, 19, 50))) == "Up to date. Checked today at 19:50.")
        #expect(text(.upToDate(checked: date(20, 9, 5))) == "Up to date. Checked yesterday at 09:05.")
        #expect(text(.upToDate(checked: date(12, 9, 5))) == "Up to date. Checked 12 Dec at 09:05.")
    }

    @Test func settingsNeverClaimsUpToDateWithoutAnAnswer() {
        for status: UpdateStatus in [.unavailable, .notChecked, .checking, .available(version: "0.2.0"),
                                     .skipped(version: "0.2.0", checked: date(21, 9)),
                                     .failed(noConnection: true), .failed(noConnection: false)] {
            #expect(!text(status).contains("Up to date"))
        }
    }

    @Test func settingsNamesASkippedVersion() {
        #expect(text(.skipped(version: "0.2.0", checked: date(21, 9, 5))) == "You skipped 0.2.0. Checked today at 09:05.")
    }

    @Test func questionWaitsForTheSecondLaunch() {
        #expect(!UpdateQuestion.shouldAsk(launches: 1, asked: false, permissionGranted: true, gameRunning: false))
        #expect(UpdateQuestion.shouldAsk(launches: 2, asked: false, permissionGranted: true, gameRunning: false))
        #expect(UpdateQuestion.shouldAsk(launches: 9, asked: false, permissionGranted: true, gameRunning: false))
    }

    @Test func questionIsAskedOnceAndNeverInTheWay() {
        #expect(!UpdateQuestion.shouldAsk(launches: 2, asked: true, permissionGranted: true, gameRunning: false))
        #expect(!UpdateQuestion.shouldAsk(launches: 2, asked: false, permissionGranted: false, gameRunning: false))
        #expect(!UpdateQuestion.shouldAsk(launches: 2, asked: false, permissionGranted: true, gameRunning: true))
    }
}
