// SPDX-License-Identifier: Apache-2.0

// These types moved to SimUseCore. iOSSimBackend is a library product, so it
// still exports them: code that imports only this module compiles as before.
// A public typealias would make `[AccessibilityElement].self` ambiguous in a
// file that imports both modules.
@_exported import struct SimUseCore.AccessibilityElement
@_exported import enum SimUseCore.ListDetector
@_exported import enum SimUseCore.OutlineFormatter
