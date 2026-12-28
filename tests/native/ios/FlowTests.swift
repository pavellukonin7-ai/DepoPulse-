import XCTest

final class FlowTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ru.logicpulse.depopulse")
    private struct Missing: Error { let label: String }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-accessibility"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func find(_ text: String, contains: Bool = false) -> XCUIElement? {
        let predicate = NSPredicate(format: contains ? "label CONTAINS %@" : "label == %@", text)
        let matches = app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex
        return matches.first(where: { $0.exists && $0.isHittable })
    }

    private func scroll() {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5,
            dy: app.keyboards.firstMatch.exists ? 0.43 : 0.76))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    private func tap(_ text: String, contains: Bool = false, scrolling: Bool = false) throws {
        for _ in 0..<(scrolling ? 10 : 4) {
            if let element = find(text, contains: contains) {
                element.tap()
                Thread.sleep(forTimeInterval: 0.6)
                return
            }
            if scrolling { scroll() }
            Thread.sleep(forTimeInterval: 0.4)
        }
        shot("failure-control")
        XCTFail("Visible control not found: " + text)
        throw Missing(label: text)
    }

    private func require(_ text: String, contains: Bool = false) throws {
        for _ in 0..<4 {
            if find(text, contains: contains) != nil { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        shot("failure-state")
        XCTFail("Expected UI state not found: " + text)
        throw Missing(label: text)
    }

    private func fill(_ label: String, _ value: String) throws {
        let identifiers = ["Депо": "depot", "Должность": "role",
            "Часовая ставка · ₽/ч": "rate", "Норма этого месяца · ч": "norm",
            "Тип работы": "kind", "Неоплачиваемые перерывы · ЧЧ:ММ-ЧЧ:ММ": "breaks",
            "Заметка · необязательно": "note"]
        let identifier = "depopulse-field-" + identifiers[label]!
        for _ in 0..<9 {
            let input = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            if input.exists && input.isHittable {
                input.tap()
                app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 64) + value)
                Thread.sleep(forTimeInterval: 0.5)
                return
            }
            scroll()
        }
        shot("failure-field")
        throw Missing(label: label)
    }

    private func date(_ value: String) throws {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", value)
        for _ in 0..<4 {
            let matches = app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex
            if let element = matches.first(where: { $0.exists && $0.isHittable }) {
                element.tap()
                Thread.sleep(forTimeInterval: 0.5)
                return
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        shot("failure-date")
        throw Missing(label: value)
    }

    private func pickFixture() throws {
        // The helper application's Documents folder is exposed by standard iOS file sharing.
        for label in ["Browse", "Обзор"] {
            if find(label) != nil { try tap(label); break }
        }
        for label in ["On My iPhone", "На iPhone"] {
            if find(label) != nil { try tap(label); break }
        }
        if find("DepoPulse Test Files") != nil { try tap("DepoPulse Test Files") }
        if find("DepoPulseFixture.json") != nil {
            try tap("DepoPulseFixture.json")
        } else {
            try tap("DepoPulseFixture", contains: true)
        }
    }

    func testCalendarProfileEditPersistenceAndImport() throws {
        let fixtureHost = XCUIApplication()
        fixtureHost.launch()
        fixtureHost.terminate()
        app.launch()
        try require("DepoPulse")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))!
        let previous = calendar.date(byAdding: .month, value: -1, to: start)!
        let format = DateFormatter()
        format.calendar = calendar
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM"
        let month = format.string(from: previous)
        let day = month + "-10"

        try tap("Предыдущий месяц")
        try date(day)
        try tap("Добавить смену")
        try tap("Ночная · 20:00–08:00")
        try require("Добавить смену")
        shot("01-night-editor")
        try tap("Сохранить смену", scrolling: true)
        try date(day)
        try require("Ночная", contains: true)
        try require("План", contains: true)
        try tap("Закрыть")

        try tap("Профиль")
        try tap("Тариф, норма и доплаты")
        try fill("Депо", "Synthetic depot")
        try fill("Должность", "Driver")
        try fill("Часовая ставка · ₽/ч", "350")
        try fill("Норма этого месяца · ч", "168")
        try tap("Сохранить профиль", scrolling: true)
        try tap("Итоги")
        try require("0 ч 00 мин")
        try tap("Включить введённый план")
        try require("12 ч 00 мин")
        shot("02-plan-report")

        try tap("Календарь")
        try date(day)
        try tap("Ночная", contains: true)
        try require("Изменить смену")
        try fill("Тип работы", "Night accepted")
        try tap("Плановая смена", scrolling: true)
        try fill("Неоплачиваемые перерывы · ЧЧ:ММ-ЧЧ:ММ", "01:00-01:30, 04:00-04:15")
        try fill("Заметка · необязательно", "Saved native note")
        try tap("Сохранить смену", scrolling: true)
        try tap("Итоги")
        try require("11 ч 15 мин")
        try require("7 ч 15 мин")
        shot("03-actual-report")
        try tap("Оценка на руки", scrolling: true)
        shot("04-pay-estimate")

        app.terminate()
        app.launch()
        try tap("Предыдущий месяц")
        try date(day)
        try require("Night accepted", contains: true)
        try require("Факт", contains: true)
        shot("05-after-process-restart")
        try tap("Закрыть")
        try tap("Профиль")
        try tap("Импортировать JSON", scrolling: true)
        try pickFixture()
        try require("Заменить график?")
        try tap("Заменить")
        try tap("Календарь")
        try date(month + "-15")
        try require("Imported shift", contains: true)
        shot("06-native-file-import")
        try tap("Закрыть")
        try tap("Профиль")
        try tap("Отменить последний импорт", scrolling: true)
        try tap("Вернуть")
        try tap("Календарь")
        try date(day)
        try require("Night accepted", contains: true)
        shot("07-import-undo")
        try tap("Закрыть")
        try tap("Профиль")
        try tap("Сохранить резервную копию JSON", scrolling: true)
        shot("08-json-share-sheet")
    }
}
