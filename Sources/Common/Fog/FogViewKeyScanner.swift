//
//  Copyright (c) 2020-2021 MobileCoin. All rights reserved.
//

// swiftlint:disable multiline_function_chains

import Foundation
import LibMobileCoin
#if canImport(LibMobileCoinCommon)
import LibMobileCoinCommon
#endif

final class FogViewKeyScanner {
    private let accountKey: AccountKey
    private let fogBlockService: FogBlockService

    init(accountKey: AccountKey, fogBlockService: FogBlockService) {
        self.accountKey = accountKey
        self.fogBlockService = fogBlockService
    }

    func viewKeyScanBlocks(
        blockRanges: [Range<UInt64>],
        completion: @escaping (Result<[KnownTxOut], ConnectionError>) -> Void
    ) {
        logger.info(
            "Fetching block ranges: \(blockRanges.map { "[\($0.lowerBound), \($0.upperBound))" })",
            logFunction: false)

        // Each block is fetched with the one before it, so that the number of outputs it should
        // carry can be read from the two cumulative counts, and a response that does not cover
        // every requested block and every output of each is refused.
        fetchBlocksTxOuts(
            ranges: Self.rangesWithPredecessors(blockRanges),
            completeFor: blockRanges
        ) {
            completion($0.map { blocksTxOuts in
                logger.info(
                    "View key scanning blocks: " +
                        "\(blockRanges.map { "[\($0.lowerBound), \($0.upperBound))" }) " +
                        "containing \(blocksTxOuts.count) TxOuts",
                    logFunction: false)

                let foundTxOuts = blocksTxOuts.compactMap {
                    $0.decrypt(accountKey: self.accountKey)
                }
                logger.info(
                    "View key scanning missed blocks found \(redacting: foundTxOuts.count) TxOuts",
                    logFunction: false)
                return foundTxOuts
            })
        }
    }

    /// What a block response says of one block: its index, the ledger's cumulative output count
    /// through that block, and how many outputs the response carries for it.
    struct BlockSummary: Equatable {
        let index: UInt64
        let globalTxoCount: UInt64
        let outputCount: UInt64
    }

    /// `ranges`, each widened to include the block before it (where there is one). A range that
    /// names no block is left out.
    static func rangesWithPredecessors(_ ranges: [Range<UInt64>]) -> [Range<UInt64>] {
        ranges.filter { !$0.isEmpty }.map {
            ($0.lowerBound > 0 ? $0.lowerBound - 1 : 0)..<$0.upperBound
        }
    }

    /// Checks that `blocks` covers every block of `ranges` and every output of each.
    ///
    /// A block is covered when the response has it, has the block before it (block 0 has none),
    /// and carries exactly as many outputs as the two cumulative counts differ by. Returns a
    /// description of the first shortfall, or `nil` when there is none.
    ///
    /// The counts are the ones the response itself carries. This detects a response that is
    /// short or inconsistent; it does not authenticate the response.
    static func incompleteness(of blocks: [BlockSummary], for ranges: [Range<UInt64>]) -> String? {
        var byIndex: [UInt64: BlockSummary] = [:]
        for block in blocks {
            if let seen = byIndex[block.index], seen != block {
                return "block \(block.index) appears twice with different contents"
            }
            byIndex[block.index] = block
        }
        for range in ranges {
            for index in range {
                guard let block = byIndex[index] else {
                    return "block \(index) is missing"
                }
                var precedingCount: UInt64 = 0
                if index > 0 {
                    guard let preceding = byIndex[index - 1] else {
                        return "block \(index - 1) is missing"
                    }
                    precedingCount = preceding.globalTxoCount
                }
                guard block.globalTxoCount >= precedingCount,
                      block.globalTxoCount - precedingCount == block.outputCount
                else {
                    return "block \(index) carries \(block.outputCount) outputs, and the " +
                        "cumulative counts say otherwise"
                }
            }
        }
        return nil
    }

    /// `blocks` as received when `required` is `nil`. Otherwise the blocks of `required`, once
    /// each, or a failure when `blocks` does not cover them (`incompleteness(of:for:)`).
    private static func blocks(
        _ blocks: [FogLedger_BlockData],
        completeFor required: [Range<UInt64>]?
    ) -> Result<[FogLedger_BlockData], ConnectionError> {
        guard let required = required else {
            return .success(blocks)
        }
        let summaries = blocks.map {
            BlockSummary(
                index: $0.index,
                globalTxoCount: $0.globalTxoCount,
                outputCount: UInt64($0.outputs.count))
        }
        if let shortfall = incompleteness(of: summaries, for: required) {
            let errorMessage = "Fog Block service response is incomplete: \(shortfall)"
            logger.error(errorMessage, logFunction: false)
            return .failure(.invalidServerResponse(errorMessage))
        }
        var seen = Set<UInt64>()
        return .success(blocks.filter { block in
            required.contains { $0.contains(block.index) } && seen.insert(block.index).inserted
        })
    }

    /// Fetches the outputs of the blocks in `ranges`.
    ///
    /// With `completeFor`, the response must cover every block of those ranges and every output
    /// of each (`incompleteness(of:for:)`), and only their outputs are returned.
    func fetchBlocksTxOuts(
        ranges: [Range<UInt64>],
        completeFor required: [Range<UInt64>]? = nil,
        completion: @escaping (Result<[LedgerTxOut], ConnectionError>) -> Void
    ) {
        var request = FogLedger_BlockRequest()
        request.rangeValues = ranges
        fogBlockService.getBlocks(request: request) {
            completion($0.flatMap {
                Self.blocks($0.blocks, completeFor: required)
            }.flatMap { blocks in
                blocks.flatMap { responseBlock -> [Result<LedgerTxOut, ConnectionError>] in
                    let globalIndexStart =
                        responseBlock.globalTxoCount - UInt64(responseBlock.outputs.count)
                    return responseBlock.outputs.enumerated().map { outputIndex, output in
                        guard let partialTxOut = PartialTxOut(output) else {
                            let errorMessage =
                                "Fog Block service returned invalid TxOut: \(output)"
                            logger.error(errorMessage, logFunction: false)
                            return .failure(.invalidServerResponse(errorMessage))
                        }

                        return .success(LedgerTxOut(
                            partialTxOut,
                            globalIndex: globalIndexStart + UInt64(outputIndex),
                            block: responseBlock.metadata))
                    }
                }.collectResult()
            })
        }
    }
}
