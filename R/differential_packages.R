#' Differential testing across two package versions
#'
#' Experimental. Run an existing tinytest or testthat suite against two versions
#' of the same package. Compare return values and conditions even when the
#' tests pass on both versions.
#'
#' @details
#' Install the build and test dependencies of both versions before running.
#' The runner installs each version in a private library and runs each selected
#' file in a fresh R process with a copy of its directory. Both versions run
#' the same local tests with the same initial random seed. Identical installations can be reused within the R session.
#'
#' Calls are matched by function and call signature within a tinytest expression
#' or a testthat description and source line. Repeated matches are paired in
#' execution order. The same call expression can receive different argument
#' values. Calls in child processes are outside recorder coverage.
#'
#' Review skips, errors and unmatched calls before interpreting the results.
#' A difference can reflect an intended change or an unstable result. Use
#' `replicate = TRUE` to check repeatability, or select the relevant parts
#' of the return value with `checks`.
#' @section Limits:
#' No reported difference does not prove that two versions are equivalent.
#'
#' * S4 generics, primitives, re-exports and R6 methods are not recorded, and
#'   the report does not list them. Internal functions are recorded only when
#'   named in `functions`. Calls between recorded functions are not compared
#'   separately.
#' * Printed output, plots, files and other side effects are not compared.
#' * Relative differences between doubles below about 1.5e-8 count as the same.
#' * Environments are compared by content, and functions by arguments, body and
#'   the variables in their immediate enclosing environment. The environments
#'   of formulas and of the test code itself are ignored.
#' * All runs use the same random seed, so `replicate` does not detect results
#'   that depend on the seed.
#' * `coverage` reports "Recording incomplete" with the name of any function
#'   which discards the recorder's exit hook, for example with
#'   `do.call(on.exit, ...)`. Ordinary calls to `on.exit()` are supported.
#' @param old,new Git revisions in the current repository or local source
#'   directories. A leading dot, slash, tilde or Windows drive prefix denotes
#'   a path. The default `new = "."` uses the current working directory,
#'   including uncommitted changes.
#' @param package Package subdirectory relative to each source root. Also
#'   used under the working directory for default test discovery.
#' @param tests Local test files or directories. Relative paths start at the
#'   current working directory. Absolute paths, `../` and `~/` are supported.
#'   A directory selects scripts starting with `test` and ending in `.R` or
#'   `.r`. By default run both `inst/tinytest` and `tests/testthat` when
#'   present. Files from both suites can be selected together. The nearest
#'   directory named `tinytest` or `testthat` determines each file's runner.
#'   Testthat requires version 3.3.2 or later and runs each file with its
#'   helpers, setup and teardown. Coverage flags partially skipped files.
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
#' @return A `version_comparison` object with the following components.
#'   * `versions` identifies the revisions or directories compared.
#'   * `absent` lists selected functions unavailable on each side.
#'   * `results` contains one row per check on a matched call, including
#'     `<conditions>`. A missing `same` value indicates no comparison.
#'   * `differences` groups changes from the first run by function, check and
#'     detail, with counts and an example file and line.
#'   * `coverage` records call counts, skips and errors for each file run.
#'   * `unmatched` lists calls recorded on only one side.
#'   * `tests` lists expectations passing on only one side.
#'   * `instability` contains checks that differed on repeated runs of one version.
#'
#'   The `comparison` column distinguishes cross-version comparisons
#'   (`"versions"`) from repeat runs (`"old"` or `"new"`).
#' @examples
#' \dontrun{
#' # Whole suite, one file, or a selection of files
#' differential_packages("main")
#' differential_packages("main", tests = "inst/tinytest/test-print.R")
#' differential_packages("~/baseline", "./candidate", tests = "../suite/tests/testthat")
#' differential_packages("main", tests = c(
#'   "tests/testthat/test-fit.R",
#'   "tests/testthat/test-predict.R"
#' ))
#'
#' differential_packages("main",
#'   functions = list(datagrid = c("grid_columns", "rows"), predictions = c("columns", "rows")),
#'   checks = list(columns = colnames, rows = nrow, grid_columns = function(x) {
#'     cols <- colnames(x)
#'     cols[cols != "rowid"]
#'   }))
#' }
#' @export
differential_packages <- function(old, new = ".", package = ".",
                                  tests = NULL, functions = NULL, checks = NULL,
                                  replicate = FALSE, jobs = 1) {
    selection <- NULL
    if (is.list(functions) && !is.null(functions)) {
        selection <- functions
        functions <- names(selection)
        if (is.null(functions) || anyNA(functions) || any(!nzchar(functions)) ||
            anyDuplicated(functions)) stop("Supply unique function names in the functions list")
    }
    stopifnot(is.null(functions) || (is.character(functions) && !anyNA(functions) &&
        all(nzchar(functions))))
    checks <- cv_checks(checks, jobs, replicate)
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
    stopifnot(length(package) == 1L, relative(package))
    suite <- cv_tests(tests, package)
    work <- tempfile("compare-versions-")
    dir.create(work)
    on.exit(unlink(work, recursive = TRUE))
    versions <- Map(function(ref, side) cv_source(ref, file.path(work, side)),
        list(old = old, new = new), c("old", "new"))
    paths <- vapply(versions, function(v) file.path(v$root, package), "")
    packages <- vapply(paths, function(p) read.dcf(file.path(p, "DESCRIPTION"), "Package")[1], "")
    if (packages[[1]] != packages[[2]]) stop("Package names differ")
    pkg <- packages[[1]]
    here <- system.file("compare", package = "tinysnapshot", mustWork = TRUE)
    installed <- lapply(paths, cv_install)
    for (side in names(versions)) versions[[side]]$lib <- installed[[side]]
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
    absent <- lapply(available, function(x) setdiff(selected, x))
    for (side in names(absent)) if (length(absent[[side]]))
        message("Absent in ", side, ": ", paste(absent[[side]], collapse = ", "))
    cv_run(versions, pkg, suite, checks_by_function, absent, replicate, jobs)
}

cv_source <- function(ref, dest) {
    git <- function(args) system2("git", args, stdout = TRUE, stderr = FALSE)
    stopifnot(is.character(ref), length(ref) == 1L, nzchar(ref))
    if (grepl("^(\\.|/|~|[A-Za-z]:)", ref)) {
        ref <- path.expand(ref)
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
