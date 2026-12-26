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
}
