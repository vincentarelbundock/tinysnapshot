#' Compare function results across two package versions
#'
#' Experimental. Runs tinytest files in fresh R processes using private package
#' installations. Both versions run the old tests and any changed or added new
#' test files. Each side starts with the same random seed. Calls in child
#' processes are outside recorder coverage. Identical installations can be reused
#' for the duration of the calling R session.
#' @param old,new Git references relative to the current repository, or directories
#'   starting with a dot, slash, tilde, or drive letter. A NULL new uses the
#'   current working tree, including uncommitted files.
#' @param package Package directory relative to the version root.
#' @param tests Test directories or individual files relative to that root.
#' @param functions A character vector runs every check on each named package
#'   function. Alternatively, supply a named list mapping each function to its
#'   complete character vector of check names. Use `character(0)` for conditions
#'   only. NULL runs every check on exported
#'   nonprimitive package closures, excluding S4 generics and re-exports.
#' @param checks Named list of extractors or lists containing extract and compare
#'   functions. Extractors must carry workspace dependencies in their closure.
#'   Comparators receive old and new values and return a logical scalar or
#'   character description. NULL compares the complete return value. By default
#'   doubles use all.equal(), whose mean relative difference may hide individual
#'   discrepancies. Other types and attributes are checked exactly. Two NULL
#'   extractions are labelled not applicable. Two extraction errors or a
#'   comparison error are labelled not compared. A one-sided NULL or extraction
#'   error is a difference. Conditions are compared for every matched call.
#' @param replicate Run each version twice to identify unstable comparisons.
#' @param jobs Maximum number of concurrent workers.
#' @return An object containing versions, per-check results, grouped differences,
#'   file coverage, unmatched calls, and tests passing on only one side.
#'   With replication, `instability` contains checks that differed across runs
#'   of the same version. `suite` identifies the source of the tests.
#' @examples
#' \dontrun{
#' compare_versions("main",
#'   functions = list(datagrid = c("grid_columns", "rows"), predictions = c("columns", "rows")),
#'   checks = list(columns = colnames, rows = nrow, grid_columns = function(x) {
#'     cols <- colnames(x)
#'     cols[cols != "rowid"]
#'   }))
#' }
#' @export
compare_versions <- function(old, new = NULL, package = ".",
                             tests = file.path(package, "inst/tinytest"),
                             functions = NULL, checks = NULL, replicate = FALSE, jobs = 1) {
    selection <- NULL
    if (is.list(functions) && !is.null(functions)) {
        selection <- functions
        functions <- names(selection)
        if (is.null(functions) || anyNA(functions) || any(!nzchar(functions)) ||
            anyDuplicated(functions)) stop("Supply unique function names in the functions list")
    }
    stopifnot(is.null(functions) || (is.character(functions) && !anyNA(functions) &&
        all(nzchar(functions))), is.numeric(jobs), length(jobs) == 1L, is.finite(jobs),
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
    for (fn in names(selection)) {
        labels <- selection[[fn]]
        if (!is.character(labels) || !is.null(dim(labels)) || anyNA(labels) ||
            any(!nzchar(labels)) || anyDuplicated(labels))
            stop("Supply unique check names for function '", fn, "'")
        unknown <- setdiff(labels, names(checks))
        if (length(unknown)) stop("Unknown check '", unknown[1L], "' for function '", fn, "'")
    }
    relative <- function(x) is.character(x) && length(x) && !anyNA(x) &&
        all(nzchar(x)) && !any(grepl("^(~|/|[A-Za-z]:)|(^|/)\\.\\.(/|$)", x))
    stopifnot(length(package) == 1L, relative(package), relative(tests))
    work <- tempfile("compare-versions-")
    dir.create(work)
    on.exit(unlink(work, recursive = TRUE))
    versions <- Map(function(ref, side) cv_source(ref, file.path(work, side)),
        list(old = old, new = new), c("old", "new"))
    paths <- vapply(versions, function(v) file.path(v$root, package), "")
    packages <- vapply(paths, function(p) read.dcf(file.path(p, "DESCRIPTION"), "Package")[1], "")
    if (packages[[1]] != packages[[2]]) stop("Package names differ")
    pkg <- packages[[1]]
    files <- lapply(versions, function(v) {
        unlist(lapply(tests, function(t) {
            p <- file.path(v$root, t)
            if (dir.exists(p)) {
                children <- list.files(p, "^test.*\\.[Rr]$")
                if (length(children)) file.path(t, children)
            } else if (file.exists(p)) t
        }), use.names = FALSE)
    })
    if (!all(file.exists(file.path(versions$old$root, tests))) || !length(files$old))
        stop("Missing old tests")
    inputs <- lapply(versions, function(v) file.path(v$root, files$new))
    modified <- if (length(files$new)) files$new[!files$new %in% files$old |
        unname(tools::md5sum(inputs$old)) != unname(tools::md5sum(inputs$new))]
    suites <- list(old = unique(files$old), new = unique(modified))
    here <- system.file("compare", package = "tinysnapshot", mustWork = TRUE)
    installed <- lapply(paths, cv_install)
    available <- lapply(installed, function(lib) callr::r(function(pkg, here, functions) {
        api <- new.env()
        sys.source(file.path(here, "capture.R"), envir = api)
        api$recordable(pkg, functions)
    }, list(pkg, here, functions), libpath = c(lib, .libPaths())))
    missing <- setdiff(functions, union(available$old, available$new))
    if (length(missing)) stop("Unknown functions: ", paste(missing, collapse = ", "))
    selected <- if (is.null(functions)) union(available$old, available$new) else functions
    checks_by_function <- stats::setNames(lapply(selected, function(fn) {
        if (is.null(selection)) checks else checks[selection[[fn]]]
    }), selected)
    extract <- lapply(checks_by_function, function(x) lapply(x, "[[", "extract"))
    absent <- lapply(available, function(x) setdiff(selected, x))
    for (side in names(absent)) if (length(absent[[side]]))
        message("Absent in ", side, ": ", paste(absent[[side]], collapse = ", "))
    tasks <- list()
    for (suite in names(suites)) for (file in suites[[suite]]) {
        for (run in seq_len(if (replicate) 2 else 1)) for (side in names(versions)) {
            tasks[[length(tasks) + 1L]] <- list(side = side, suite = suite, name = file,
                run = run, file = file.path(versions[[suite]]$root, file),
                out = file.path(work, paste0("events", length(tasks))))
        }
    }
    pending <- list()
    on.exit(for (p in pending) p$kill(), add = TRUE)
    next_task <- 1L
    while (next_task <= length(tasks) || length(pending)) {
        while (next_task <= length(tasks) && length(pending) < jobs) {
            t <- tasks[[next_task]]
            pending[[as.character(next_task)]] <- callr::r_bg(function(here, ...) {
                api <- new.env()
                sys.source(file.path(here, "worker.R"), envir = api)
                api$run_file(..., here = here)
            }, list(here = here, task = t, lib = installed[[t$side]], pkg = pkg,
                functions = selected, extract = extract),
                libpath = c(installed[[t$side]], .libPaths()), supervise = TRUE,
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

cv_source <- function(ref, dest) {
    git <- function(args) system2("git", args, stdout = TRUE, stderr = FALSE)
    if (is.null(ref)) {
        ref <- git(c("rev-parse", "--show-toplevel"))
        if (!length(ref)) ref <- getwd()
    }
    stopifnot(is.character(ref), length(ref) == 1L, nzchar(ref))
    if (grepl("^(\\.|/|~|[A-Za-z]:)", ref)) {
        if (!dir.exists(ref)) stop("Missing version directory: ", ref)
        ref <- normalizePath(ref, mustWork = TRUE)
        dir.create(dest)
        entries <- setdiff(list.files(ref, all.files = TRUE, no.. = TRUE), ".git")
        if (!all(file.copy(file.path(ref, entries), dest, recursive = TRUE)))
            stop("Could not copy ", ref)
        return(list(root = dest, id = ref))
    }
    sha <- suppressWarnings(git(c("rev-parse", "--verify", "--end-of-options",
        shQuote(paste0(ref, "^{commit}")))))
    if (!length(sha)) stop("Unknown Git reference ", ref, ". Check origin/", ref)
    archive <- tempfile(tmpdir = dirname(dest), fileext = ".tar")
    root <- git(c("rev-parse", "--show-toplevel"))
    if (system2("git", c("-C", shQuote(root), "archive", "-o", shQuote(archive), sha)))
        stop("git archive failed")
    dir.create(dest)
    utils::untar(archive, exdir = dest)
    list(root = dest, id = sha)
}

cv_install <- function(path) {
    files <- sort(list.files(path, all.files = TRUE, recursive = TRUE, full.names = TRUE))
    deps <- utils::installed.packages()[, c("LibPath", "Package", "Version", "Built")]
    metadata <- file.path(deps[, "LibPath"], deps[, "Package"], "Meta", "package.rds")
    key <- digest::digest(list(R.version.string, .libPaths(), deps, file.mtime(metadata),
        stats::setNames(unname(tools::md5sum(files)), substring(files, nchar(path) + 2L))))
    lib <- file.path(tempdir(), paste0("tinysnapshot-lib-", key))
    if (!dir.exists(lib)) {
        tmp <- tempfile(tmpdir = tempdir())
        dir.create(tmp)
        on.exit(unlink(tmp, recursive = TRUE))
        callr::rcmd("INSTALL", c("-l", tmp, path), libpath = .libPaths(),
            fail_on_status = TRUE)
        if (!file.rename(tmp, lib)) stop("Cannot publish installation")
    }
    lib
}
