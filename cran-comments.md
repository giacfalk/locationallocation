## Resubmission

This is a resubmission. Thank you for the review of version 0.2.1. In this
version (0.2.2) I have:

* Omitted the redundant "Tools to" at the start of the Description, which
  now starts with "Solves Maximal Coverage Location-Allocation problems".

* Replaced `\dontrun{}` with `\donttest{}`. Only two examples used
  `\dontrun{}`, in `friction()` and `traveltime()`, and both download data
  (from the Malaria Atlas Project and OpenStreetMap), so they are now in
  `\donttest{}`. They no longer use `cache = TRUE`, so they write nothing
  outside `tempdir()`. All other examples are unwrapped: they run offline,
  with a small friction surface bundled with the package (`inst/extdata`),
  in less than 5 seconds each (the slowest, `allocation()`, takes 2.9 s
  locally).

* Increased the version number to 0.2.2, because 0.2.1 had already been
  released on GitHub.

The incoming checks of earlier versions flagged the following words in the
DESCRIPTION as possibly misspelled. They are spelled correctly: "ReVelle"
and "Teitz" are author names (Church and ReVelle, 1974; Teitz and Bart,
1968), "et al." is the standard abbreviation used in citations, and
"geospatial" is a common technical term.

## R CMD check results

0 errors | 0 warnings | 1 note

* This is a new submission. The note may also list the words in the
  DESCRIPTION discussed above.

`R CMD check --as-cran` also runs the `\donttest{}` examples successfully
(they take about 2 minutes in total, depending on the response time of the
online services).

## Test environments

* Local: Windows 11, R 4.5.3.
* GitHub Actions: macOS (R release), Windows (R release), Ubuntu (R release
  and oldrel-1).

## Comments

* The package downloads data from online services (the Malaria Atlas Project
  and OpenStreetMap). If the OpenStreetMap servers are unavailable,
  `friction()` gives a warning and uses the Malaria Atlas Project surface
  instead; if all sources of a friction surface fail, it stops with an
  informative error. Tests run offline and mock all online requests.
* Downloaded data are only written to disk when users explicitly set
  `cache = TRUE`, in the directory given by `tools::R_user_dir()` (or
  another directory set by the user).
