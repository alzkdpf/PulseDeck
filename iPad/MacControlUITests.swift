import XCTest

final class MacControlUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier:"local.pulsedeck.tablet")
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launch()
    }
    func tap(_ name:String) {
        let key = app.buttons["macControl." + name]
        XCTAssertTrue(key.waitForExistence(timeout:12),name)
        let enabled = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:key)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:12),.completed)
        print("PD_TAP",name,key.label)
        key.tap()
        sleep(2)
        let alert = app.alerts.firstMatch
        if alert.exists {
            let details = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator:" · ")
            XCTFail("버튼 " + name + " 실행 오류 · " + details)
        }
    }
    func testSpotlight() { tap("Spotlight"); tap("Spotlight") }
    func testSwitch() { tap("앱 전환"); tap("앱 전환") }
    func testDesktop() { tap("데스크탑 보기"); tap("데스크탑 보기") }
    func testHideRestore() { tap("모든 창 숨기기"); tap("숨긴 앱 복원") }
    func testCustom() throws {
        let key = app.buttons["macControl.PD 아이콘 테스트"]
        try XCTSkipUnless(key.waitForExistence(timeout:6), "Mac에서 PD 아이콘 테스트 버튼을 먼저 등록하세요.")
        XCTAssertTrue(key.label.contains("PD 아이콘 테스트"))
        tap("PD 아이콘 테스트")
    }
}

final class MediaUITests: XCTestCase {
    private func openSidebar() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier:"local.pulsedeck.tablet")
        app.launch()
        let play = app.buttons["media.playPause"]
        XCTAssertTrue(play.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["미디어"].exists)
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"), object:play)
        XCTAssertEqual(XCTWaiter.wait(for:[ready], timeout:12),.completed)
        let dial = app.descendants(matching:.any)["media.volume"]
        XCTAssertTrue(dial.exists)
        print("PD_LAYOUT",dial.frame,play.frame)
        return app
    }
    func testDialTouchDoesNotJump() {
        let app = openSidebar()
        let dial = app.descendants(matching:.any)["media.volume"]
        let initial = dial.value as? String
        XCTAssertNotNil(initial)
        XCTAssertNotEqual(initial,"—")
        dial.coordinate(withNormalizedOffset:CGVector(dx:0.86,dy:0.5)).tap()
        sleep(1)
        XCTAssertEqual(dial.value as? String,initial)
        let snap = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        snap.name = "Media sidebar"
        snap.lifetime = .keepAlways
        add(snap)
    }
    func testSidebarTransport() throws {
        let app = openSidebar()
        for key in ["playPause","playPause","nextTrack","previousTrack"] {
            let button = app.buttons["media." + key]
            XCTAssertTrue(button.isHittable)
            print("PD_TAP", key)
            button.tap()
            sleep(2)
            if app.alerts.firstMatch.exists {
                XCTFail(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator:" "))
                return
            }
        }
    }
}

final class ShortcutDensityUITests: XCTestCase {
    func testHomeGrid() {
        let app = XCUIApplication(bundleIdentifier:"local.pulsedeck.tablet")
        app.launch()
        let modes = [("compact",6),("spacious",3),("medium",4)]
        func select(_ mode:String) -> XCUIElement { app.buttons["density." + mode] }
        guard select("medium").waitForExistence(timeout:10) else { return XCTFail("홈의 크기 선택기가 없습니다.") }
        let original = modes.first { select($0.0).isSelected }?.0 ?? "medium"
        defer { select(original).tap() }
        for (mode,cols) in modes {
            let button = select(mode)
            button.tap()
            XCTAssertTrue(button.isSelected)
            let cells = app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH 'shortcut.'")).allElementsBoundByIndex
            let frames = cells.map(\.frame)
            guard let top = frames.map(\.minY).min() else { XCTFail("단축키를 찾지 못했습니다."); return }
            let first = frames.filter { abs($0.minY-top) < 1 }
            print("PD_GRID",mode,first.count,first.first ?? .zero)
            XCTAssertEqual(first.count,cols)
            let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            shot.name = mode
            shot.lifetime = .keepAlways
            add(shot)
            if mode == "compact" {
                app.terminate()
                app.launch()
                XCTAssertTrue(select(mode).waitForExistence(timeout:10))
                XCTAssertTrue(select(mode).isSelected)
            }
        }
    }
}
