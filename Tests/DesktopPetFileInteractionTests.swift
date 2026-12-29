import XCTest

final class DesktopPetFileInteractionTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1000)

    func testDefaultAndSingleUseConfirmationRequest() {
        var pet = DesktopPetFileInteraction()
        XCTAssertFalse(pet.consumeTrash(at: start))
        pet.toggleTrash(at: start)
        XCTAssertTrue(pet.consumeTrash(at: start.addingTimeInterval(29)))
        XCTAssertFalse(pet.consumeTrash(at: start.addingTimeInterval(29)))
        pet.toggleTrash(at: start)
        XCTAssertFalse(pet.consumeTrash(at: start.addingTimeInterval(30)))
        pet.toggleTrash(at: start)
        pet.toggleTrash(at: start)
        XCTAssertFalse(pet.armed(at: start))
    }

    func testHoverExitAndSuccessfulStorage() {
        var pet = DesktopPetFileInteraction()
        pet.begin(.hover, at: start)
        XCTAssertEqual(pet.frame(at: start), .approach)
        XCTAssertEqual(pet.frame(at: start.addingTimeInterval(0.3)), .reach)
        pet.leave()
        XCTAssertNil(pet.frame(at: start.addingTimeInterval(0.4)))
        pet.begin(.stored, at: start)
        pet.leave()
        XCTAssertEqual(pet.frame(at: start), .hug)
        XCTAssertEqual(pet.frame(at: start.addingTimeInterval(0.6)), .success)
        XCTAssertEqual(pet.frame(at: start.addingTimeInterval(1.2)), .wink)
        XCTAssertNil(pet.frame(at: start.addingTimeInterval(1.4)))
    }

    func testTrashFeedbackAndReducedMotion() {
        var pet = DesktopPetFileInteraction()
        pet.begin(.recycled, at: start)
        let now = start.addingTimeInterval(0.2)
        XCTAssertEqual(pet.frame(at: now), .nibble)
        XCTAssertEqual(pet.pose(at: now, animated: false)?.scaleY, 1)
        XCTAssertEqual(pet.pose(at: now, animated: false)?.wobble, 0)
        XCTAssertNil(pet.frame(at: start.addingTimeInterval(2)))
    }
}
