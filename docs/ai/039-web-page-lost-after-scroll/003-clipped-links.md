# 003 — Check complete links when a point is below the display

The two cases at the end of [002](002-edge-links.md) recur six times in
30 one-point scrolls on a page with 30-point rows. The first link crosses
the bottom of the display. The centre of the link is at y = 669 to 674 on a
669-point display. A missing centre here is not evidence of a bad frame.

On the SQLite document list, the first corner of a link matched and the
second was below the display. In three positions on the open Duo, all three
checks on each of three complete links matched. On the 17 Pro, the second
corner was on the screen but hit the next link. The other five complete
links checked across those three positions also hit the next row. Their
centres can still match. Do not treat the two failures alike.

Keep the offset search ahead of both alternatives. Moving the corner check
from 2 to 4 points inside a link would hide a 4-point shift to the right.
Clamping the point to the last visible row would test a different place.
Use complete links from the existing samples instead. Do not replace a
failed check on the screen, or override an offset that failed verification.

The application root on the open Duo was 669 by 951 even though the
interface was 951 by 669. The first version of the check used 951 for the
bottom and did not recover either page. Use the existing calibration of the
secondary display to decide whether the point and the replacement links
are on the screen. Keep the original bounds for the offset search.

If only the first centre is outside, use a complete link no wider than the
first one. The centre of a wider link can hide a horizontal shift. Keep the
budget of five distinct links and 13 points. If the lower corner is the
missing point, first check the original centre if it is on the screen. A
shift can put that centre on the next row even when the other rows are
far apart and all their checks pass. Also require three complete links to
pass both corners and the centre, for at most ten points in total. A
mismatch ends the check. A successful read
also looks up the controls that now have frames. Count those requests
separately from the verification budget.
