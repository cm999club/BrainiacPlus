// LAB BRANCH ONLY: the gestures of the new bar, tried in the simulator.
import XCTest

final class BarUITests: XCTestCase {
    // Made in `start`, on the main actor.
    @MainActor private var app: XCUIApplication!

    @MainActor override func setUp() async throws {
        continueAfterFailure = true
        start()
    }

    @MainActor private func start(_ section: String = "dashboard") {
        app = XCUIApplication()
        app.launchEnvironment["BRAINIAC_DEMO"] = ProcessInfo.processInfo.environment["BRAINIAC_DEMO"] ?? ""
        app.launchEnvironment["BRAINIAC_DEMO_SECTION"] = section
        app.launch()
        XCTAssertTrue(app.buttons["rail.core"].waitForExistence(timeout: 30), "the rail is there")
    }

    @MainActor private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @MainActor private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.7)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = (isPhone ? "iphone-" : "ipad-") + name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor private func title(_ starts: String, _ what: String) {
        let island = app.buttons.matching(identifier: "island").matching(
            NSPredicate(format: "label BEGINSWITH %@", starts)).firstMatch
        XCTAssertTrue(island.waitForExistence(timeout: 6), "\(what): the Isola says \(starts)")
    }

    @MainActor func test1Rail() {
        for (id, name) in [("projects", "Progetti"), ("chat", "Chat"), ("agents", "Agenti"), ("dashboard", "Plancia")] {
            app.buttons["rail.\(id)"].tap()
            title(name, "rail \(id)")
        }
    }

    @MainActor func test2Core() {
        app.buttons["rail.core"].tap()
        // One line is a text field, more lines a text view: whichever it is.
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "placeholderValue == 'Cosa vuoi fare?' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the Core's field")
        shot("core")
        field.tap()
        field.typeText("Un reel sul pane")
        shot("core-scrivo")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.12)).tap()
        shot("core-chiuso")
        XCTAssertFalse(field.exists, "a tap outside closes the Core")
        XCTAssertTrue(app.buttons["rail.core"].waitForExistence(timeout: 5), "the rail is back")
    }

    @MainActor func test3Island() {
        app.buttons["island"].firstMatch.tap()
        let search = app.textFields["Cerca progetto o sezione"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the Isola opens")
        shot("isola")
        search.tap()
        search.typeText("macc")
        shot("isola-cerca")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macchina'")).firstMatch.tap()
        title("Macchina", "from the search")
        shot("macchina")
        if isPhone {
            app.buttons["Indietro"].firstMatch.tap()
            title("Plancia", "back from Macchina")
        }
    }

    @MainActor func test4ProjectAndSwipe() {
        app.buttons["island"].firstMatch.tap()
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reel della colazione'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 8), "projects to reopen")
        project.tap()
        title("Reel della colazione", "the project")
        shot("progetto")
        if isPhone {
            app.buttons["rail.files"].tap()
            Thread.sleep(forTimeInterval: 1)
            shot("progetto-file")
            swipeBack()
            title("Reel della colazione", "swipe back from the files")
            app.buttons["rail.brand"].tap()
            title("Brand", "the brand")
            app.buttons["rail.skills"].tap()
            title("Skill", "the skills")
            app.buttons["rail.threads"].tap()
            title("Reel della colazione", "the threads are the project")
        }
        swipeBack()
        title("Progetti", "swipe back from the project")
        shot("progetti")
        // At the first page the gesture does nothing, and the app still answers.
        swipeBack()
        app.buttons["rail.dashboard"].tap()
        title("Plancia", "still alive")
    }

    @MainActor private func swipeBack() {
        Thread.sleep(forTimeInterval: 0.8)
        // On iPad the pages start after the rail.
        let x: CGFloat = isPhone ? 1 : 93
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 420))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 300, dy: 0)))
        Thread.sleep(forTimeInterval: 0.8)
    }
}
