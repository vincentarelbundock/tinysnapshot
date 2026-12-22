# In-process recorder for differential testing.
#
# Each target function's body is wrapped, in the loaded namespace of a disposable
# process, so that its return value and conditions are written to disk. We do not
# use trace(): its exit hook cannot see errors or warnings which are caught inside
# expect_error() or expect_warning().

save_atomic <- function(x, path) {
    tmp <- paste0(path, ".tmp")
    saveRDS(x, tmp, compress = "gzip")
    if (!file.rename(tmp, path)) stop("Cannot save ", path)
}

# Replace inlined values (e.g. from do.call) so that a call is cheap to deparse.
clean_call <- function(x) {
    if (is.call(x)) {
        for (i in seq_along(x)) {
            el <- x[[i]]
            if (missing(el) || is.null(el)) next
            x[[i]] <- clean_call(el)
        }
        x
    } else if (is.name(x) || (is.atomic(x) && length(x) <= 5 && is.null(attributes(x)))) {
        x
    } else {
        as.name(paste0("<", class(x)[1], ">"))
    }
}

signature_of <- function(call) {
    out <- tryCatch(
        paste(deparse(clean_call(call), width.cutoff = 500L), collapse = " "),
        error = function(e) "<undeparsable>")
    substr(gsub("[[:space:]]+", " ", out), 1, 2000)
}

# on.exit(expr) discards earlier hooks, including the recorder's. Restore the
# recorder's hook right after each such call. Nested functions and quoted code
# are left alone because they do not run in the recorded function's frame.
keep_hook <- function(x, hook) {
    if (!is.call(x)) return(x)
    head <- paste(deparse(x[[1L]]), collapse = "")
    if (head %in% c("function", "quote", "bquote", "substitute", "expression", "~")) return(x)
    if (head %in% c("on.exit", "base::on.exit")) {
        args <- tryCatch(as.list(match.call(function(expr, add, after) NULL, x)),
            error = function(e) list())
        if (isTRUE(args$add)) return(x)
        return(call("{", x, hook))
    }
    for (i in seq_along(x)) {
        el <- x[[i]]
        if (missing(el) || !is.call(el)) next
        x[[i]] <- keep_hook(el, hook)
    }
    x
}

# Bound in the environments of the test file, whose contents are not results.
test_marker <- ".__tinysnapshot_test__"

# Exported functions which belong to the package: no re-exports, data or S4 generics.
recordable <- function(pkg, functions = NULL) {
    ns <- asNamespace(pkg)
    if (is.null(functions)) functions <- sort(getNamespaceExports(pkg))
    Filter(function(fn) {
        f <- get0(fn, envir = ns, inherits = FALSE)
        is.function(f) && !is.primitive(f) && !isS4(f)
    }, functions)
}

# Extractors are indexed first by recorded function, then by check name.
recorder_new <- function(dir, functions, extract, location) {
    stack <- list()
    busy <- FALSE
    n <- 0L
    ns <- NULL
    no_value <- structure(list(), class = "diff_no_value")
    captured <- 0L
    lost <- character()
    test_env <- NULL
    dir.create(dir, recursive = TRUE, showWarnings = FALSE)

    run_checks <- function(x, fn) {
        seed <- get0(".Random.seed", globalenv(), inherits = FALSE)
        on.exit({
            if (is.null(seed)) {
                suppressWarnings(rm(".Random.seed", envir = globalenv()))
            } else {
                assign(".Random.seed", seed, envir = globalenv())
            }
        })
        lapply(extract[[fn]], function(f) {
            tryCatch({
                v <- suppressMessages(suppressWarnings(f(x)))
                if (is.null(v)) list(status = "null") else list(status = "ok", value = v)
            }, error = function(e) list(status = "error", note = conditionMessage(e)))
        })
    }

    # Mark the frames between a call and the test file's environment.
    mark <- function(env) {
        if (is.null(test_env)) return(invisible())
        chain <- list()
        while (!identical(env, emptyenv())) {
            chain <- c(chain, list(env))
            if (identical(env, test_env)) {
                for (e in chain) try(assign(test_marker, TRUE, envir = e), silent = TRUE)
                break
            }
            env <- parent.env(env)
        }
        invisible()
    }

    enter <- function(fn, call, caller) {
        if (busy) return(invisible())
        # A function can replace its on.exit hook. Discard its stale entry
        # before classifying the next call, including a call to the same name.
        if (length(stack)) {
            frames <- sys.frames()
            while (length(stack)) {
                last <- stack[[length(stack)]]
                if (last$frame <= length(frames) && identical(last$environment, frames[[last$frame]])) break
                finish(last, "lost_exit", NULL)
            }
        }
        n <<- n + 1L
        depth <- length(stack) + 1L
        here <- sys.parent()
        role <- "top"
        if (depth > 1L) {
            # A user-written argument is forced from a test environment, without eval().
            role <- "internal"
            if (!identical(topenv(caller), ns)) {
                role <- "argument"
                for (k in seq_len(here)[seq_len(here) > stack[[depth - 1L]]$frame]) {
                    if (identical(sys.function(k), base::eval)) role <- "internal"
                }
            }
        }
        if (role != "internal") mark(caller)
        pos <- if (role != "internal") location()
        ev <- list(
            id = n, parent = if (depth > 1L) stack[[depth - 1L]]$id else 0L,
            depth = depth, fn = fn, role = role,
            expr = pos$expr, line = pos$line,
            signature = signature_of(call), environment = parent.frame(),
            conditions = list(), last_error = NULL, frame = here)
        stack[[depth]] <<- ev
        if (role != "internal") captured <<- captured + 1L
        invisible()
    }

    # Build the handler for the call which was just entered. Outer wrappers see the
    # same condition again, so it is attributed to the innermost recorded call only.
    handler <- function() {
        if (busy || !length(stack)) return(function(cond) NULL)
        id <- stack[[length(stack)]]$id
        function(cond) {
            if (busy) return(NULL)
            kind <- intersect(c("error", "warning", "message"), class(cond))[1]
            if (is.na(kind)) return(NULL)
            msg <- gsub("\033\\[[0-9;]*m", "", conditionMessage(cond))
            rec <- list(kind = kind, class = class(cond), message = msg)
            top <- length(stack)
            for (i in seq_len(top)) {
                if (stack[[i]]$id != id) next
                if (i == top || stack[[top]]$role == "internal") stack[[i]]$conditions <<- c(stack[[i]]$conditions, list(rec))
                if (kind == "error") stack[[i]]$last_error <<- rec
            }
            NULL
        }
    }

    # A hook can run twice in one frame, or in the frame of a local() block.
    # Only the first one in the recorded function's own frame counts.
    leave <- function(value) {
        if (busy) return(invisible())
        frame <- parent.frame()
        if (!any(vapply(stack, function(ev) identical(ev$environment, frame), NA)))
            return(invisible())
        busy <<- TRUE
        on.exit(busy <<- FALSE)
        # Entries above this one lost their exit hook.
        while (!identical(stack[[length(stack)]]$environment, frame)) {
            finish(stack[[length(stack)]], "lost_exit", NULL)
        }
        ev <- stack[[length(stack)]]
        if (inherits(value, "diff_no_value")) {
            finish(ev, if (is.null(ev$last_error)) "unwound" else "error", NULL)
        } else {
            finish(ev, "value", value)
        }
        invisible()
    }

    finish <- function(ev, outcome, value) {
        force(ev) # Callers pass the last element of the stack, removed below.
        stack[[length(stack)]] <<- NULL
        if (ev$role == "internal") return(invisible())
        ev$outcome <- outcome
        ev$frame <- NULL
        ev$environment <- NULL
        if (outcome == "lost_exit") lost <<- union(lost, ev$fn)
        ok <- tryCatch({
            if (outcome == "value") {
                ev$checks <- run_checks(value, ev$fn)
            }
            save_atomic(ev, file.path(dir, sprintf("e%06d.rds", ev$id)))
            TRUE
        }, error = function(e) conditionMessage(e))
        if (!isTRUE(ok)) {
            ev$checks <- NULL
            ev$capture_failure <- ok
            save_atomic(ev, file.path(dir, sprintf("e%06d.rds", ev$id)))
        }
    }

    # The last calls in a file can also have lost their exit hook.
    flush <- function() {
        while (length(stack)) finish(stack[[length(stack)]], "lost_exit", NULL)
    }

    original_call <- function(call, original) {
        call[[1L]] <- original
        call
    }

    wrap <- function(fn, f) {
        code <- body(f)
        original <- f
        hook <- bquote(on.exit(.(leave)(returnValue(.(no_value))), add = TRUE))
        # UseMethod must run in the generic's own frame, not in a promise
        # forced by withCallingHandlers(). Replay the unevaluated call in
        # its caller, substituting the original generic to avoid recursion.
        if ("UseMethod" %in% all.names(code)) {
            code <- bquote(eval(.(original_call)(sys.call(), .(f)), parent.frame()))
        } else {
            code <- keep_hook(code, hook)
        }
        body(f) <- bquote({
            .(enter)(.(fn), sys.call(), parent.frame())
            .(hook)
            withCallingHandlers(.(code), condition = .(handler)())
        })
        attr(f, "diff_recorded") <- TRUE
        # Reports compare the original when a result contains a recorded function.
        attr(f, "diff_original") <- original
        f
    }

    replace <- function(fn, f, env) {
        locked <- bindingIsLocked(fn, env)
        if (locked) unlockBinding(fn, env)
        assign(fn, f, envir = env)
        if (locked) lockBinding(fn, env)
    }

    substitute_function <- function(pkg, implementation) {
        fn <- functions[[1L]]
        # Retain closure formals and the original call for match.call().
        f <- if (is.primitive(implementation)) {
            wrap(fn, function(...) eval(original_call(sys.call(), implementation), parent.frame()))
        } else {
            wrap(fn, implementation)
        }
        if (!is.null(pkg) && pkg != "base") {
            ns <<- asNamespace(pkg)
            original <- get(fn, ns, inherits = FALSE)
            # A replacement may call the original, e.g. function(x) stats::sd(x) + 1.
            # In that case forward the nested call without re-entering the recorder.
            if (!identical(original, implementation)) {
                delegates <- function(caller) {
                    length(stack) && identical(caller, stack[[length(stack)]]$environment)
                }
                body(f) <- bquote({
                    if (.(delegates)(parent.frame())) {
                        return(eval(.(original_call)(sys.call(), .(original)), parent.frame()))
                    }
                    .(body(f))
                })
                attr(f, "diff_recorded") <- TRUE
                attr(f, "diff_original") <- implementation
            }
            replace(fn, f, ns)
            attached <- paste0("package:", pkg)
            if (attached %in% search() && exists(fn, as.environment(attached), inherits = FALSE))
                replace(fn, f, as.environment(attached))
        }
        f
    }

    # The package must not be attached yet: attaching copies the bindings.
    install <- function(pkg) {
        stopifnot(!paste0("package:", pkg) %in% search())
        ns <<- asNamespace(pkg)
        have <- recordable(pkg, functions)
        for (fn in have) replace(fn, wrap(fn, get(fn, ns, inherits = FALSE)), ns)
        have
    }

    intact <- function(pkg, fns) {
        all(vapply(fns, function(f) {
            isTRUE(attr(get(f, envir = asNamespace(pkg)), "diff_recorded"))
        }, logical(1)))
    }

    list(install = install, substitute_function = substitute_function, intact = intact,
        flush = flush, set_test_env = function(env) test_env <<- env,
        count = function() captured, lost = function() lost)
}
