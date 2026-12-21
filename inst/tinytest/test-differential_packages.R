library(tinysnapshot)
local({
    root <- tempfile()
    dir.create(root)
    on.exit(unlink(root, recursive = TRUE))
    make <- function(side) {
        path <- file.path(root, side)
        dir.create(file.path(path, "R"), recursive = TRUE)
        tests <- file.path(path, "inst", "tinytest")
        dir.create(tests, recursive = TRUE)
        writeLines(c("Package: snapshotfixture", "Version: 1.0", "Title: Fixture",
            "Description: A comparison fixture.", "License: MIT",
            "Author: T", "Maintainer: T <t@example.com>"), file.path(path, "DESCRIPTION"))
        writeLines("export(sample_value)", file.path(path, "NAMESPACE"))
        code <- if (side == "old") "list(a = 1, rowid = 1L)" else "list(a = 1)"
        writeLines(sprintf("sample_value <- function() { warning('%s'); %s }", side, code),
            file.path(path, "R", "value.R"))
        writeLines(c("for (i in 1:3) expect_warning(sample_value())",
            "stop('continued')", "x <- suppressWarnings(sample_value())",
            "expect_true(length(x) == 1L)",
            "if (length(x) == 1L) suppressWarnings(sample_value())"), file.path(tests, "test-value.R"))
        if (side == "new") writeLines("expect_warning(sample_value())",
            file.path(tests, "test-added.R"))
        path
    }
    old <- make("old")
    new <- make("new")
    wd <- setwd(new)
    on.exit(setwd(wd), add = TRUE, after = FALSE)
    # Only the local tests run, even when both package trees contain tests.
    writeLines("stop('wrong suite')", file.path(old, "inst/tinytest/test-old.R"))
    checks <- list(fields = names, missing = function(x) NULL,
        broken = function(x) stop("failed"), id = function(x) x$rowid,
        process = function(x) Sys.getpid(),
        custom = list(extract = length, compare = function(old, new) old >= new))
    x <- differential_packages(old, new, checks = checks, replicate = TRUE, jobs = 2)
    expect_equal(nrow(x$coverage), 8L)
    expect_equal(sum(grepl("continued", x$coverage$errors)), 4L)
    expect_true(nrow(x$instability) > 0L && all(x$instability$check == "process"))
    fields <- subset(x$differences, check == "fields")
    expect_equal(fields$objects, 5L)
    expect_false(any(grepl("wrong suite", x$coverage$errors)))
    expect_false("suite" %in% names(x$coverage))
    expect_equal(fields$detail, "removed rowid")
    expect_equal(nrow(x$unmatched), 2L)
    expect_true(all(x$unmatched$side == "new"))
    expect_true(all(x$tests$passing == "new") && nrow(x$tests) == 2L)
    expect_true(all(x$results$detail[x$results$check == "broken"] == "not compared"))
    expect_true(all(x$results$detail[x$results$check == "missing"] == "not applicable"))
    cross <- subset(x$results, comparison == "versions")
    expect_true(all(!cross$same[cross$check == "id"]))
    expect_true(all(cross$same[cross$check == "custom"]))
    expect_true(all(!cross$same[cross$check == "<conditions>"]))
    # Duplicate relative and absolute paths select a file only once.
    added <- differential_packages("../old", ".", tests = c("inst/tinytest/test-added.R",
        file.path(new, "inst/tinytest/test-added.R")))
    expect_equal(added$coverage$file, rep("inst/tinytest/test-added.R", 2))
    expect_equal(added$coverage$calls, c(1L, 1L))
    if (.Platform$OS.type == "unix") {
        home <- callr::r(function() {
            tinysnapshot::differential_packages("~/old", "~/new",
                tests = "~/new/inst/tinytest/test-added.R", jobs = 2)
        }, env = c(HOME = root))
        expect_equal(home$versions$old, normalizePath(old))
        expect_equal(home$coverage$calls, c(1L, 1L))
    }
    for (path in c(old, new)) {
        writeLines(c("export(sample_value)", "export(other)"), file.path(path, "NAMESPACE"))
        writeLines("other <- function() 3L", file.path(path, "R", "other.R"))
        writeLines(c("other()", "suppressWarnings(sample_value())"),
            file.path(path, "inst", "tinytest", "test-scoped.R"))
    }
    marker <- tempfile(tmpdir = root)
    scoped_checks <- list(fields = names, number = list(
        extract = function(x) {
            if (!is.integer(x)) file.create(marker)
            x
        },
        compare = function(old, new) "custom comparison"))
    scoped <- differential_packages(old, new, tests = "inst/tinytest/test-scoped.R",
        functions = list(sample_value = "fields", other = "number"), checks = scoped_checks)
    expect_equal(scoped$coverage$file, rep("inst/tinytest/test-scoped.R", 2))
    expect_false(file.exists(marker))
    expect_equal(scoped$results$check[scoped$results$fn == "sample_value"], c("<conditions>", "fields"))
    expect_equal(scoped$results$check[scoped$results$fn == "other"], c("<conditions>", "number"))
    expect_equal(scoped$differences$detail[scoped$differences$fn == "other"], "custom comparison")
    only <- differential_packages(old, new, tests = "inst/tinytest/test-scoped.R",
        functions = list(sample_value = character(0)))
    expect_equal(only$results$check, "<conditions>")
    expect_false(only$results$same)
    expect_error(differential_packages(old, functions = list(other = "typo")),
        "Unknown check 'typo' for function 'other'")
    # A working tree includes edits and added tests after the named commit.
    setwd(old)
    git <- function(args) stopifnot(system2("git", args, stdout = FALSE, stderr = FALSE) == 0L)
    git("init")
    git(c("add", "."))
    git(c("-c", "user.name=Fixture", "-c", "user.email=test@example.org",
        "-c", "commit.gpgsign=false", "commit", "-m", "fixture"))
    writeLines("sample_value <- function() list(a = 1)", "R/value.R")
    writeLines("x <- sample_value()", "inst/tinytest/test-added.R")
    tree <- differential_packages("HEAD", checks = list(fields = names))
    expect_equal(tree$versions$new, normalizePath(old))
    expect_equal(nchar(tree$versions$old), 40L)
    expect_true(any(tree$differences$detail == "removed rowid"))
    expect_true(any(basename(tree$coverage$file) == "test-added.R"))
    # A third directory can supply the same tests to two Git revisions.
    external <- file.path(root, "external", "inst", "tinytest")
    dir.create(external, recursive = TRUE)
    writeLines("expect_warning(sample_value())", file.path(external, "test-external.R"))
    setwd("R")
    separate <- differential_packages("HEAD", "HEAD", tests = "../../external/inst/tinytest")
    expect_equal(basename(separate$coverage$file), rep("test-external.R", 2))
    expect_equal(separate$coverage$calls, c(1L, 1L))
    expect_equal(nrow(separate$differences), 0L)
    setwd(old)
    expect_error(differential_packages("HEAD", functions = "nosuchfunction"), "Unknown functions")
    expect_error(differential_packages(old, new, checks = list(bad = list(extract = names))),
        "Invalid check")
})

# A terminated worker has neither expectations nor a completed event list.
failed <- list(name = "test-crash.R", run = 1L,
    result = list(errors = "worker exited", skipped = FALSE))
empty <- tinysnapshot:::cv_report(list(c(failed, side = "old"), c(failed, side = "new")),
    list(value = list(extract = identity)), list(old = "old", new = "new"), list())
expect_equal(nrow(empty$coverage), 2L)
expect_equal(nrow(empty$results), 0L)
