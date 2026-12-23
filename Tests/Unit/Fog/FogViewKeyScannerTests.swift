//
//  Copyright (c) 2020-2021 MobileCoin. All rights reserved.
//

@testable import MobileCoin
import XCTest

class FogViewKeyScannerTests: XCTestCase {

    private typealias Block = FogViewKeyScanner.BlockSummary

    /// Blocks `first...last`, each carrying `outputs` outputs, counted from `before`.
    private func blocks(_ indices: ClosedRange<UInt64>, outputs: UInt64 = 3, before: UInt64 = 100)
        -> [FogViewKeyScanner.BlockSummary]
    {
        indices.map {
            Block(
                index: $0,
                globalTxoCount: before + ($0 - indices.lowerBound + 1) * outputs,
                outputCount: outputs)
        }
    }

    func testRangesAreWidenedByTheBlockBefore() {
        XCTAssertEqual(
            FogViewKeyScanner.rangesWithPredecessors([10..<12, 0..<2, 1..<2]),
            [9..<12, 0..<2, 0..<2])
    }

    func testARangeThatNamesNoBlockIsNotRequested() {
        XCTAssertEqual(FogViewKeyScanner.rangesWithPredecessors([10..<10, 0..<0, 5..<6]), [4..<6])
        XCTAssertEqual(FogViewKeyScanner.rangesWithPredecessors([]), [])
    }

    func testACompleteResponseIsAccepted() {
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: blocks(9...11), for: [10..<12]))
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: [], for: []))
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: blocks(9...11), for: [10..<10]))
    }

    func testBlockZeroNeedsNoPredecessor() {
        let genesis = [Block(index: 0, globalTxoCount: 16, outputCount: 16)]
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: genesis, for: [0..<1]))
        let short = [Block(index: 0, globalTxoCount: 16, outputCount: 15)]
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: short, for: [0..<1]))
    }

    func testAMissingBlockIsRefused() {
        let response = blocks(9...11).filter { $0.index != 11 }
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12]))
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: [], for: [10..<12]))
    }

    func testAMissingPredecessorIsRefused() {
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: blocks(10...11), for: [10..<12]))
    }

    func testABlockWithFewerOutputsThanTheCountsSayIsRefused() {
        var response = blocks(9...11)
        response[1] = Block(index: 10, globalTxoCount: response[1].globalTxoCount, outputCount: 2)
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12]))
    }

    func testABlockWithMoreOutputsThanTheCountsSayIsRefused() {
        var response = blocks(9...11)
        response[2] = Block(index: 11, globalTxoCount: response[2].globalTxoCount, outputCount: 4)
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12]))
    }

    func testACumulativeCountThatGoesBackwardsIsRefused() {
        let response = [
            Block(index: 9, globalTxoCount: 100, outputCount: 3),
            Block(index: 10, globalTxoCount: 99, outputCount: 3),
        ]
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<11]))
    }

    func testABlockGivenTwiceWithDifferentContentsIsRefused() {
        var response = blocks(9...11)
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: response + response, for: [10..<12]))
        response.append(Block(index: 10, globalTxoCount: 1, outputCount: 1))
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12]))
    }

    func testEveryRangeIsChecked() {
        let response = blocks(9...11) + blocks(19...20)
        XCTAssertNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12, 20..<21]))
        XCTAssertNotNil(FogViewKeyScanner.incompleteness(of: response, for: [10..<12, 20..<22]))
    }
}
