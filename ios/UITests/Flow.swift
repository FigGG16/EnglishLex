import XCTest

final class Flow: XCTestCase {
  func testStudy() {
    let app = XCUIApplication()
    app.launchEnvironment["LEX_TEST"] = UUID().uuidString
    app.launch()
    XCTAssertTrue(app.buttons["继续学习"].waitForExistence(timeout: 15))
    app.buttons["继续学习"].tap()
    app.buttons["播放"].tap()
    let field = app.textFields.firstMatch
    field.tap()
    app.typeText("wrong")
    app.buttons["提交听写"].tap()
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS '已加入复习'")).firstMatch
        .waitForExistence(timeout: 4))
    app.terminate()
    app.launch()
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS '到期 1'")).firstMatch
        .waitForExistence(timeout: 10))
    app.buttons["先复习"].tap()
    app.buttons["显示答案"].tap()
    app.buttons["记得 · Good"].tap()
    XCTAssertTrue(app.staticTexts["暂无到期卡"].waitForExistence(timeout: 5))
  }
  func testWriting() {
    let app = XCUIApplication()
    app.launchEnvironment["LEX_TEST"] = UUID().uuidString
    app.launch()
    app.buttons["继续学习"].tap()
    app.buttons.containing(NSPredicate(format: "label CONTAINS '练习方式'")).firstMatch.tap()
    app.buttons["写作"].tap()
    app.textViews.firstMatch.tap()
    app.typeText("My first draft")
    app.buttons["锁定作答并自评"].tap()
    app.buttons["独立完成"].tap()
    app.swipeUp()
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'My first draft'")).firstMatch
        .waitForExistence(timeout: 5))
  }
}
extension Flow {
  func testReader() {
    let app = XCUIApplication()
    app.launchEnvironment["LEX_TEST"] = UUID().uuidString
    app.launch()
    app.tabBars.buttons["教材"].tap()
    app.buttons.containing(NSPredicate(format: "label CONTAINS 'The last train'")).firstMatch.tap()
    let mask = app.switches["遮挡原文"].firstMatch
    XCTAssertTrue(mask.waitForExistence(timeout: 5))
    mask.switches.firstMatch.tap()
    XCTAssertTrue(
      app.staticTexts["Can we still catch the last train?"].waitForExistence(timeout: 4))
    app.buttons["Can"].firstMatch.exists
      ? app.buttons["Can"].firstMatch.tap() : app.buttons["can"].firstMatch.tap()
    app.buttons["阅读"].tap()
    app.alerts.buttons["好"].tap()
    app.tabBars.buttons["今日"].tap()
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS '到期 1'")).firstMatch
        .waitForExistence(timeout: 5))
  }
}
