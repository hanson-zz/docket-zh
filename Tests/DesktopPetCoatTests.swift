import XCTest

final class DesktopPetCoatTests: XCTestCase {
    func testOnlyLegacyPandaSprites() {
        for name in ["pointer-panda-atlas", "pet-panda-idle", "pet-sprite-grass-1", "pet-sprite-cat-walk1"] {
            XCTAssertNil(DesktopPetCoat.profile(for: name))
        }
        for name in ["laptop", "center", "blink", "look-left", "emote-happy"] {
            XCTAssertEqual(DesktopPetCoat.profile(for: "pet-sprite-lively-" + name), .lively)
        }
        for name in ["walk-1", "walk-18", "run-3", "carry-1"] {
            XCTAssertEqual(DesktopPetCoat.profile(for: "pet-sprite-" + name), .movement)
        }
        XCTAssertEqual(DesktopPetCoat.profile(for: "pet-sprite-front-sleep-1"), .standard)
    }

    func testRepresentativeFurTonesApproachAtlas() {
        let laptop = DesktopPetCoat.lively.tone(247, 110, 25, alpha: 255)
        XCTAssertEqual(laptop.0, 226, accuracy: 10)
        XCTAssertEqual(laptop.1, 146, accuracy: 8)
        XCTAssertEqual(laptop.2, 94, accuracy: 6)
        let walk = DesktopPetCoat.movement.tone(182, 100, 42, alpha: 255)
        XCTAssertEqual(walk.0, 196, accuracy: 6)
        XCTAssertEqual(walk.1, 114, accuracy: 6)
        XCTAssertEqual(walk.2, 64, accuracy: 7)
    }

    func testProtectedColorsAndEdges() {
        for profile in [DesktopPetCoat.lively, .movement, .standard] {
            for rgb in [(252, 231, 205), (61, 30, 18), (152, 150, 150), (30, 85, 203)] {
                XCTAssertTrue(profile.tone(rgb.0, rgb.1, rgb.2, alpha: 255) == rgb)
            }
            for alpha in 0...255 {
                let pixel = profile.tone(alpha, alpha / 2, alpha / 5, alpha: alpha)
                XCTAssertTrue(pixel.2 >= 0 && pixel.2 <= pixel.1 && pixel.1 <= pixel.0 && pixel.0 <= alpha)
            }
        }
    }

    func testSharedCoatSelection() {
        for name in ["panda-scene-drink", "panda-state-alert", "notch-panda-hang", "pet-sprite-file-0",
                     "pet-sprite-lively-laptop", "magnetic-sleep", "water-glass-panda", "focus-mascot-panda-idle"] {
            XCTAssertNotNil(PandaCoat(name: name), name)
        }
        for name in ["pointer-panda-atlas", "magnetic-board", "WaterPanda-skeleton", "focus-mascot-cat-idle",
                     "pet-sprite-grass-1", "pet-sprite-cat-walk1"] {
            XCTAssertNil(PandaCoat(name: name), name)
        }
    }

    func testCreamAndCocoaProtectProps() throws {
        let coat = try XCTUnwrap(PandaCoat(name: "magnetic-awake"))
        let cheek = coat.tone(250, 234, 215, alpha: 255, x: 500, y: 340)
        XCTAssertTrue(cheek == (250, 235, 217))
        let paw = coat.tone(240, 122, 34, alpha: 255, x: 410, y: 540)
        let head = coat.tone(240, 122, 34, alpha: 255, x: 600, y: 200)
        XCTAssertLessThan(paw.0, head.0)
        XCTAssertLessThan(head.0 - head.2, 206)
        let laptop = try XCTUnwrap(PandaCoat(name: "panda-scene-ai-input"))
        XCTAssertTrue(laptop.tone(240, 122, 34, alpha: 255, x: 200, y: 800) == (240, 122, 34))
        for rgb in [(250, 250, 250), (252, 179, 178), (23, 110, 211)] {
            XCTAssertTrue(coat.tone(rgb.0, rgb.1, rgb.2, alpha: 255, x: 420, y: 910) == rgb)
        }
    }

    func testPremultipliedCoatAndMatchingPoses() throws {
        let awake = try XCTUnwrap(PandaCoat(name: "magnetic-awake"))
        let asleep = try XCTUnwrap(PandaCoat(name: "magnetic-sleep"))
        for a in 0...255 {
            let color = awake.tone(a, a / 2, a / 6, alpha: a, x: 835, y: 540)
            XCTAssertTrue(color == asleep.tone(a, a / 2, a / 6, alpha: a, x: 835, y: 540))
            XCTAssertTrue(color.2 >= 0 && color.2 <= color.1 && color.1 <= color.0 && color.0 <= a)
        }
    }
}
