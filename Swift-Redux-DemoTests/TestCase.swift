//
//  TestCase.swift
//  Swift-Redux-DemoTests
//

import Testing

/// One case of a parameterized test (`@Test(arguments:)`).
///
/// Each test declares its own struct with the values it needs, named for what they are:
///
///     struct ScreenTestCase: TestCase {
///         let purpose: String        // what the case checks, in Japanese
///         let current: StartScreen   // values the test uses
///         let expected: StartScreen  // expected result
///     }
protocol TestCase: Sendable, CustomTestStringConvertible {
    associatedtype Expected: Sendable

    /// What the case checks, in Japanese. Shown as the case's name in the test results.
    var purpose: String { get }
    var expected: Expected { get }
}

extension TestCase {
    var testDescription: String { purpose }
}
