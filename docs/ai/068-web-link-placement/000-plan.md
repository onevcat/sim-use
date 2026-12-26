# 068 — Web links after scrolling: Plan

| | |
| --- | --- |
| **Status** | Planned |
| **Anchor date** | 2026-12-26 |
| **Related** | [Numbered targets](../017-alias-verification/000-plan.md), [Remote frames](../039-web-page-lost-after-scroll/000-investigation.md) |

## Background

On an iPhone 17 Pro simulator with iOS 27.2, a page of 21-point links
stopped at scrollY 15921. Both the numbered and the label tap on row 775
reported success. The page received two clicks on row 776. The flat tree
already contained the link. No gap in the tree needed a search, so the
remote frame check had no sample from the page.

In a separate WKWebView, move the scroll view to 2296 points, then add
one third of a point. The link height changes from 21 to 21.021. A native
label beside it stays 21 points high. This agrees with the conversion of
a 1000-point reference rectangle to an enclosing integer rectangle in
[WebKit](https://github.com/WebKit/WebKit/blob/007b79b9c1fe687c589d9d7cb47eff51a6b812ee/Source/WebKit/UIProcess/WebPageProxy.cpp#L15165-L15204).
The error grows with document depth. On 26.5 the height changes to 22,
but the error stays below a point. An integer height is not evidence of
this scale error.

## Design

Use the original web frames, including those that need no search. Estimate
the vertical translation at a boundary between links. Check a second
boundary before using the transform. Keep the display and the tap in the
same space, including activation points. Do not change native elements.

If the positions cannot be corrected, keep the existing outline and warn
the caller. Before sending input, find the upper and lower limits of the
selected element. Refuse if either limit or the identity is uncertain.
A point query at the reported centre is not enough: at scrollY 10483 it
returned row 516 and a tap there clicked 517. Do not scroll or replay.

## Verification

Compare the page's click log with each requested target. Check for no
touch on refusal. Include the flat tree, half-row boundaries, rotated
screens, ordinary pages and the integer heights on 26.5. Count extra
reads separately for placement and for one selected target.

## Compatibility

List the targets first. A correction is optional. Check the current web
frames, not the device name, OS version, or scroll depth. When the frames
have no sign of a scale error, use the normal path with no extra requests.
The 1001:1000 ratio is one observed shape, not a condition for safety.
If another ratio appears, keep the positions, warn, and check the selected
control's hit interval without using a scale. A known scene offset still
takes precedence over a page correction.
