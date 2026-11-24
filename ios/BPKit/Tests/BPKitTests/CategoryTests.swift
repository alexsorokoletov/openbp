// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

// American Heart Association (2017) categories. The higher category of the two numbers wins.
@Suite struct CategoryTests {
    @Test(arguments: [
        (119, 79, BPCategory.normal),
        (100, 60, .normal),
        (120, 79, .elevated),
        (129, 79, .elevated),
        (130, 79, .stage1),
        (125, 80, .stage1),     // diastolic decides
        (139, 89, .stage1),
        (140, 70, .stage2),
        (120, 90, .stage2),     // diastolic decides
        (118, 92, .stage2),
        (185, 125, .stage2),
    ])
    func classify(sys: Int, dia: Int, expected: BPCategory) {
        #expect(BPCategory(systolic: sys, diastolic: dia) == expected)
    }

    @Test func countsInsideAndOutside() {
        let values = [(118, 76), (125, 78), (132, 84), (128, 82), (145, 92)]
        let stats = BPCategory.Stats(values.map { BPCategory(systolic: $0.0, diastolic: $0.1) })
        #expect(stats.total == 5)
        #expect(stats.count(.stage1) == 2)
        #expect(stats.count(.normal) == 1)
        #expect(stats.outside(.stage1) == 3)
        #expect(stats.percent(.stage1) == 40)
    }

    @Test func emptyStats() {
        let stats = BPCategory.Stats([])
        #expect(stats.total == 0)
        #expect(stats.percent(.normal) == 0)
    }
}
