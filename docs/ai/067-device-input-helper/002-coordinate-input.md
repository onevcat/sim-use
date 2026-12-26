# 067 — Input at a point

| | |
| --- | --- |
| **Date** | 2026-12-26 |
| **Follows** | [000-plan.md](000-plan.md) |

The first commands that use the helper: `tap` and `long-press` at a point,
`swipe`, and `button home`. An element on a physical device still goes over the
accessibility channel (007).

## Command

`sim-use-device-input <version> send <request>` sends one input. The request
is a `DeviceInputRequest` as JSON: the UDID and a tap, a swipe or Home. The
module `DeviceInputProtocol` has the request, the reply and the rules below, so
both programs use the same types and unit tests need no device.

`IOSDeviceInput` starts the helper that is beside sim-use, with the shared
version. When the helper ends without a reply, the result is
`outcome_unknown`: it is possible that the input was sent.

## Coordinates

Points of the screen in its present orientation, origin at the top left. That is
a pixel of `sim-use screenshot`, divided by the scale. A later `ui` with frames
must use the same points.

## Checks before an input

The helper reads the lock state, the details and the displays of the device
with `devicectl`, at the same time. idb needs two of the three answers, so the
patch gives them to sim-use through a `review` closure in place of a second
read. A refusal sends nothing. Each has its own `code`:

| `code` | Reason for the check |
| --- | --- |
| `device_locked` | CoreDevice accepts input for a locked device and reports success. |
| `device_not_wired` | CoreDevice changes to Wi-Fi without a message. When the cable was removed, 2 of 24 taps got lost and all were reported as sent. |
| `stale_orientation` | After a turn by 180 degrees with `devicectl device orientation set`, an iPad often keeps the old orientation of its display. idb then sends the touch to the opposite point. The orientation of the device was always correct, so the two are compared. |
| `point_off_screen` | A pixel position is the usual mistake. The hint has the scale. |

- The orientation check is only for an iPad. An iPhone that was turned by hand
  was always correct, and with the rotation lock on, a difference is normal.
- After an input, the helper reads the connection again. If it changed, the
  result is `outcome_unknown`.
- The helper stays for 0.5 s after an input. CoreDevice drops an input that is
  still on its way when the process ends.
- The first event of a connection arrives 0.14 s to 0.18 s later than the ones
  after it. A press or a swipe is thus shorter on the device than it was sent:
  0.62 s for 0.8 s, and 0.13 s for a swipe of 0.3 s. The helper adds 0.15 s to
  the pause after the first event.
- Only iOS 26 and 27 were measured. On other versions the command works and
  gives the advisory `unverified_os_version`.

## Time

Median of 12 taps on an iPad Pro 11 (iPadOS 26.7.4, cable, debug build):

| Part | Seconds |
| --- | --- |
| Start sim-use and the helper, load CoreDevice | 0.17 |
| Read and check the state of the device | 0.31 |
| Connect, and send the touch (0.05 s long) | 0.59 |
| Wait for the delivery, and check the connection | 0.52 |
| **Total** | **1.60** |

Each command connects again, so taps in sequence have the same time. A
connection that stays open is the correction. It belongs to the daemon and is
not part of this change.

## Tests

`make e2e-device` builds, signs and installs the Playground, runs
`IOSDeviceInputE2ETests`, removes the Playground and restores the orientation.
The Playground scene `baseline-touch-record` records the touches that UIKit
receives. The tests compare these with the points that were sent, and never
trust sim-use for the result. They cover the four orientations of an iPad, the
hold time, a swipe, Home, a point from a screenshot, and half turns, where a
tap must arrive at its point or be refused.

`make e2e-device ARGS=--manual` adds the cases that need a person: lock, a turn
by hand, and a cable that is removed.

The Playground gets a bundle identifier of its own on the device, because the
script removes it.
