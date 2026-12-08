//
//  FlowLayoutTests.swift
//  NidusTests
//
//  FlowLayout wraps what doesn't fit to the next row at full size, with its
//  own gap between rows when given (0.8.1: the day ribbon's legend).
//

import AppKit
import SwiftUI
import Testing
@testable import Nidus

@MainActor
@Suite struct FlowLayoutTests {
    private func height(width: CGFloat, lineSpacing: CGFloat?) -> CGFloat {
        let flow = FlowLayout(spacing: 13, lineSpacing: lineSpacing) {
            ForEach(0..<3) { _ in Color.red.frame(width: 100, height: 10) }
        }
        let view = NSHostingView(rootView: flow.frame(width: width).fixedSize(horizontal: false, vertical: true))
        return view.fittingSize.height
    }

    @Test func entriesThatFitStayOnOneRow() {
        #expect(height(width: 400, lineSpacing: 4) == 10)
    }

    @Test func theRestWrapsWithTheLineSpacing() {
        #expect(height(width: 250, lineSpacing: 4) == 24)
        #expect(height(width: 250, lineSpacing: nil) == 33, "without a line spacing, rows are as far apart as entries")
    }
}
