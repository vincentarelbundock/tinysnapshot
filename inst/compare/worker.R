# Executed in a disposable R process with the selected library first.
run_file <- function(task, lib, pkg, functions, extract, here) {
    source(file.path(here, "capture.R"), local = TRUE)
    libs <- unique(c(lib, .libPaths()))
    .libPaths(libs)
    Sys.setenv(R_LIBS = paste(libs, collapse = .Platform$path.sep))
    stopifnot(normalizePath(dirname(getNamespaceInfo(loadNamespace(pkg), "path"))) ==
        normalizePath(lib))
    rec <- recorder_new(task$out, functions, extract)
    recorded <- rec$install(pkg)
    suppressPackageStartupMessages(library(pkg, character.only = TRUE))
    suppressPackageStartupMessages(library(tinytest))
    # Give each worker a writable copy, including helpers and fixtures.
    wd <- tempfile()
    dir.create(wd)
    if (!all(file.copy(dirname(task$file), wd, recursive = TRUE))) stop("Cannot copy tests")
    file <- file.path(wd, basename(dirname(task$file)), basename(task$file))
    setwd(dirname(file))
    runner <- tinytest::run_test_file
    scope <- new.env(parent = environment(runner))
    environment(runner) <- scope
    errors <- character()
    skipped <- FALSE
    # Intercept the runner's top-level evaluation only. Preserve source positions,
    # tinytest's expectation environment, and work done before an expression fails.
    scope$eval <- function(expr, envir) {
        frame <- parent.frame()
        on.exit(skipped <<- isTRUE(frame$o$exit))
        tryCatch(base::eval(expr, envir), error = function(e) {
            errors <<- c(errors, sprintf("line %s: %s", frame$o$fst, conditionMessage(e)))
        })
    }
    set.seed(1L)
    tt <- runner(file, verbose = 0, color = FALSE)
    tests <- lapply(tt, function(x) list(line = as.integer(attr(x, "fst")),
        call = paste(deparse(attr(x, "call")), collapse = " "), pass = as.logical(x)[1]))
    events <- list.files(task$out, "^e[0-9]+\\.rds$", full.names = TRUE)
    lost <- rec$count() - length(events) + rec$lost()
    if (lost || !rec$intact(pkg, recorded)) errors <- c(errors, "Recording incomplete")
    list(events = events, tests = tests,
        errors = errors, skipped = skipped)
}
