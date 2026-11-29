import XCTest

final class BrowsingTests: XCTestCase {
    @MainActor func testOfflineFeedDetailAndPagination() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 10))

        let bakery = app.descendants(matching: .any)["note-bakery"].firstMatch
        XCTAssertTrue(bakery.waitForExistence(timeout: 5))
        bakery.tap()

        XCTAssertTrue(app.staticTexts["转角面包房｜早晨九点的阳光、可颂与冰手冲"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["photo-gallery"].firstMatch.exists)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["小周不想起早"].waitForExistence(timeout: 5))
        app.navigationBars.firstMatch.buttons.firstMatch.tap()

        let foodChannel = app.buttons["channel-homefeed.food_v3"]
        XCTAssertTrue(foodChannel.waitForExistence(timeout: 5))
        foodChannel.tap()
        XCTAssertTrue(app.descendants(matching: .any)["note-coffee"].firstMatch.waitForExistence(timeout: 5))

        let recommendChannel = app.buttons["channel-homefeed_recommend"]
        recommendChannel.tap()

        let nextNote = app.descendants(matching: .any)["note-weekend"].firstMatch
        for _ in 0..<6 where !nextNote.exists {
            app.swipeUp()
        }
        XCTAssertTrue(nextNote.waitForExistence(timeout: 5))
    }

    @MainActor func testOfflineSettingsAndAddressValidation() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 10))

        let settingsButton = app.buttons["connection-settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()

        XCTAssertTrue(app.navigationBars["连接设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["Bearer token"].exists)
        app.buttons["保存并连接"].tap()
        XCTAssertTrue(app.staticTexts["请输入有效的 HTTPS 服务地址。"].waitForExistence(timeout: 3))
        app.buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
    }
}
