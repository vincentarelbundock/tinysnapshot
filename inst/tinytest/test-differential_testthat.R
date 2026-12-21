library(tinysnapshot)
if (!requireNamespace("testthat", quietly = TRUE)) exit_file("testthat not installed")

local({
    root <- tempfile()
    dir.create(root)
    on.exit(unlink(root, recursive = TRUE))
    make <- function(side) {
        path <- file.path(root, side)
        dir.create(file.path(path, "R"), recursive = TRUE)
        dir.create(file.path(path, "tests"))
        fixtures <- system.file("tinytest/fixtures/testthat", package = "tinysnapshot")
        stopifnot(file.copy(fixtures, file.path(path, "tests"), recursive = TRUE))
        tests <- file.path(path, "tests", "testthat")
        saveRDS(2L, file.path(tests, "input.rds"))
        writeLines(c("Package: thatfixture", "Version: 1.0", "Title: Fixture",
            "Description: A comparison fixture.", "License: MIT",
            "Author: T", "Maintainer: T <t@example.com>",
            "Suggests: testthat", "Config/testthat/edition: 3"), file.path(path, "DESCRIPTION"))
        writeLines(c("export(value)", "S3method(value,default)"), file.path(path, "NAMESPACE"))
        # Exercise S3 dispatch even inside helpers and condition expectations.
        writeLines(c("internal <- function() TRUE", "value <- function(x) UseMethod('value')",
            "value.default <- function(x) {",
            sprintf("  if (x == 0) stop('error %s')", side),
            sprintf("  if (x == -1) warning('warning %s')", side),
            sprintf("  if (x == -2) message('message %s')", side),
            if (side == "old") "  x" else "  x + 1", "}"), file.path(path, "R", "value.R"))
        if (side == "new") writeLines("expect_equal(value(16), 16)", file.path(tests, "test-added.R"))
        path
    }
    old <- make("old")
    new <- make("new")
    wd <- setwd(new)
    on.exit(setwd(wd), add = TRUE, after = FALSE)
    x <- differential_packages(old, new, jobs = 2)
    expect_equal(nrow(x$coverage), 10L)
    forms <- subset(x$coverage, basename(file) == "test-forms.R")
    expect_equal(forms$skipped, c(TRUE, FALSE))
    expect_true(all(grepl("fixture interruption", forms$errors)))
    expect_equal(grepl("old only", forms$errors), c(TRUE, FALSE))
    expect_false(any(nzchar(x$coverage$errors[basename(x$coverage$file) != "test-forms.R"])))
    skipped <- subset(x$coverage, basename(file) == "test-skip.R")
    expect_true(nrow(skipped) == 2L && all(skipped$skipped) && all(skipped$calls == 0L))
    expect_equal(x$unmatched$side, c("new", "new"))
    expect_true(all(startsWith(x$unmatched$call, c("partial skip ", "early exit "))))

    values <- subset(x$results, check == "value")
    expect_equal(nrow(values), 25L)
    expect_false(anyNA(values$line))
    expect_equal(sum(!values$same, na.rm = TRUE), 24L)
    expect_equal(sum(basename(values$file) == "test-added.R"), 1L)
    conditions <- subset(x$results, check == "<conditions>" & !same)
    expect_equal(nrow(conditions), 3L)
    expect_true(all(grepl("old.*to.*new", conditions$detail)))
    old_only <- sub("^[0-9]+ ", "", x$tests$expectation[x$tests$passing == "old"])
    expect_equal(sort(old_only), sort(c("<file>", "ordinary block", "qualified single expression",
        "outer / inner / handles nesting", "outer / restores the parent", "generated 7",
        "generated 8", "aliased", "aliased.1", "after error", "nested / child", "nested",
        "mapped 19", "mapped 20", "same helper after exit", "older style / legacy",
        "snapshot", "<file>")))
    expect_equal(sub("^[0-9]+ ", "", x$tests$expectation[x$tests$passing == "new"]),
        c("ordinary block", "partial skip", "early exit"))

    one <- differential_packages(old, new, tests = "tests/testthat/test-forms.R", jobs = 2)
    expect_equal(one$coverage$calls, forms$calls)
    expect_equal(one$coverage$file, rep("tests/testthat/test-forms.R", 2))
    expect_equal(one$tests$expectation, x$tests$expectation[basename(x$tests$file) == "test-forms.R"])
    selected <- c("tests/testthat/test-legacy.r", "tests/testthat/test-added.R")
    two <- differential_packages(old, new, tests = selected, jobs = 2)
    expect_equal(two$coverage$file, rep(selected, each = 2))
    expect_equal(two$coverage$calls, rep(1L, 4))

    dir.create("inst/tinytest", recursive = TRUE)
    writeLines("expect_equal(value(17), 17)", "inst/tinytest/test-tiny.R")
    mixed <- differential_packages(old, new,
        tests = c("tests/testthat/test-legacy.r", "inst/tinytest"), jobs = 2)
    expect_equal(mixed$coverage$calls, rep(1L, 4))
    expect_equal(mixed$tests$passing, c("old", "old"))
    expect_false(any(nzchar(mixed$coverage$errors)))

    file.copy("tests/testthat/test-legacy.r", "custom.R")
    expect_error(differential_packages(old, new, tests = "custom.R"),
        "directory named tinytest or testthat")
})
