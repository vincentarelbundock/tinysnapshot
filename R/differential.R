cv_checks <- function(checks, jobs, replicate) {
    stopifnot(is.numeric(jobs), length(jobs) == 1L, is.finite(jobs),
        jobs >= 1, jobs == as.integer(jobs),
        is.logical(replicate), length(replicate) == 1L, !is.na(replicate))
    if (is.null(checks)) checks <- list(value = identity)
    stopifnot(is.list(checks), length(checks) > 0L, !is.null(names(checks)),
        !anyNA(names(checks)), all(nzchar(names(checks))), !anyDuplicated(names(checks)),
        !"<conditions>" %in% names(checks))
    checks <- lapply(checks, function(x) {
        if (is.function(x)) return(list(extract = x, compare = NULL))
        if (!is.list(x) || !identical(sort(names(x)), c("compare", "extract")) ||
            !all(vapply(x, is.function, logical(1)))) stop("Invalid check")
        x
    })
    checks
}

cv_tests <- function(tests, package = ".") {
    if (is.null(tests)) {
        dirs <- file.path(package, c("inst/tinytest", "tests/testthat"))
        tests <- dirs[dir.exists(dirs)]
        if (!length(tests)) stop("No local inst/tinytest or tests/testthat directory found")
    }
    stopifnot(is.character(tests), length(tests) > 0L, !anyNA(tests), all(nzchar(tests)))
    tests <- path.expand(tests)
    missing <- tests[!file.exists(tests)]
    if (length(missing)) stop("Missing tests: ", paste(missing, collapse = ", "))
    files <- unlist(lapply(tests, function(path) {
        if (!dir.exists(path)) return(path)
        list.files(path, "^test.*[.][Rr]$", full.names = TRUE)
    }), use.names = FALSE)
    if (!length(files)) stop("No test files found")
    paths <- normalizePath(files, winslash = "/", mustWork = TRUE)
    keep <- !duplicated(paths)
    paths <- paths[keep]
    framework <- vapply(strsplit(dirname(paths), "/", fixed = TRUE), function(parts) {
        runners <- parts[parts %in% c("tinytest", "testthat")]
        if (length(runners)) runners[[length(runners)]] else NA_character_
    }, "")
    if (anyNA(framework))
        stop("Test files must be under a directory named tinytest or testthat: ",
            paste(paths[is.na(framework)], collapse = ", "))
    if ("testthat" %in% framework && !requireNamespace("testthat", quietly = TRUE,
        versionCheck = list(op = ">=", version = "3.3.2")))
        stop("Install testthat >= 3.3.2 to run testthat suites")
    list(files = files[keep], paths = paths, framework = framework)
}

cv_run <- function(versions, pkg, suite, checks_by_function, absent, replicate, jobs) {
    here <- system.file("compare", package = "tinysnapshot", mustWork = TRUE)
    work <- tempfile("differential-")
    dir.create(work)
    on.exit(unlink(work, recursive = TRUE))
    extract <- lapply(checks_by_function, function(x) lapply(x, "[[", "extract"))
    tasks <- list()
    for (i in seq_along(suite$paths)) {
        for (run in seq_len(if (replicate) 2 else 1)) for (side in names(versions)) {
            tasks[[length(tasks) + 1L]] <- list(side = side, name = suite$files[i],
                framework = suite$framework[i], run = run, file = suite$paths[i],
                out = file.path(work, paste0("events", length(tasks))))
        }
    }
    pending <- list()
    on.exit(for (p in pending) p$kill(), add = TRUE)
    next_task <- 1L
    while (next_task <= length(tasks) || length(pending)) {
        while (next_task <= length(tasks) && length(pending) < jobs) {
            t <- tasks[[next_task]]
            version <- versions[[t$side]]
            pending[[as.character(next_task)]] <- callr::r_bg(function(here, ...) {
                api <- new.env()
                sys.source(file.path(here, "worker.R"), envir = api)
                api$run_file(..., here = here)
            }, list(here = here, task = t, lib = version$lib, pkg = pkg,
                functions = names(checks_by_function), extract = extract,
                implementation = version$implementation),
                libpath = c(version$lib, .libPaths()), supervise = TRUE,
                stdout = file.path(work, paste0("stdout-", next_task)),
                stderr = file.path(work, paste0("stderr-", next_task)))
            next_task <- next_task + 1L
        }
        for (i in names(pending)) if (!pending[[i]]$is_alive()) {
            result <- tryCatch(pending[[i]]$get_result(), error = function(e)
                list(events = list.files(tasks[[as.integer(i)]]$out, "^e[0-9]+\\.rds$",
                    full.names = TRUE), errors = conditionMessage(e), skipped = FALSE))
            tasks[[as.integer(i)]]$result <- result
            pending[[i]] <- NULL
        }
        if (length(pending)) Sys.sleep(0.1)
    }
    callr::r(cv_report, list(tasks, checks_by_function, lapply(versions, "[[", "id"), absent),
        package = TRUE)
}
