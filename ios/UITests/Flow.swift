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
extension Flow {
  func testMicrophoneDenied() {
    let app = XCUIApplication()
    app.launchEnvironment["LEX_TEST"] = UUID().uuidString
    app.launchEnvironment["LEX_DENY_MIC"] = "1"
    app.launch()
    app.tabBars.buttons["复习"].tap()
    app.buttons["离线导入"].tap()
    app.buttons["载入示例 A"].tap()
    let confirm = app.alerts.buttons["确认导入"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 4))
    confirm.tap()
    app.buttons["openInbox"].tap()
    app.buttons["item-i1"].tap()
    if !app.buttons["approve"].isHittable { app.swipeUp() }
    app.buttons["approve"].tap()
    XCTAssertTrue(app.navigationBars["建议收件箱"].waitForExistence(timeout: 4))
    app.navigationBars.buttons.firstMatch.tap()
    app.swipeUp()
    app.buttons["录制跟读"].tap()
    XCTAssertTrue(app.alerts.staticTexts["未授权麦克风，可继续听写和自评"].waitForExistence(timeout: 4))
    app.alerts.buttons["好"].tap()
    app.buttons["跳过，不计错"].tap()
    XCTAssertTrue(app.buttons["继续复习已跳过的卡"].waitForExistence(timeout: 4))
  }
  func testObservationReviewAndQuiz() {
    let app = XCUIApplication()
    app.launchEnvironment["LEX_TEST"] = UUID().uuidString
    func tap(_ label: String) {
      let b = app.buttons[label].firstMatch
      if !b.exists || !b.isHittable {
        if !b.waitForExistence(timeout: 2) || !b.isHittable { app.swipeUp() }
      }
      XCTAssertTrue(b.exists, label)
      b.tap()
    }
    app.launch()
    app.tabBars.buttons["复习"].tap()
    tap("离线导入")
    tap("载入示例 A")
    tap("确认导入")
    tap("openInbox")
    tap("item-i3")
    tap("approve")
    XCTAssertTrue(app.navigationBars["建议收件箱"].waitForExistence(timeout: 4))
    app.navigationBars.buttons.firstMatch.tap()
    tap("已口述，查看参考")
    tap("记得 · Good")
    XCTAssertTrue(app.staticTexts["暂无到期卡"].waitForExistence(timeout: 4))
    tap("课后小测")
    tap("开始小测")
    tap("已口述，查看参考")
    XCTAssertTrue(app.buttons["自评答对"].waitForExistence(timeout: 4))
    app.terminate()
    app.launch()
    app.tabBars.buttons["复习"].tap()
    tap("课后小测")
    tap("quizHistory")
    tap("需要再练")
    tap("提交小测")
    tap("确认强化 · 保留原排期")
    XCTAssertTrue(app.buttons["已关联原卡 · 打开额外练习"].waitForExistence(timeout: 4))
  }
}
