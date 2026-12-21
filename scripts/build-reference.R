# Render the public R functions with typst-doc, then replace its combined
# manual with an index linking to individual Calepin pages.
out <- "docs-src/reference"
dir.create(out, recursive = TRUE, showWarnings = FALSE)
inputs <- list.files("man", pattern = "[.]Rd$", full.names = TRUE)
inputs <- inputs[!grepl("-package[.]Rd$", inputs)]
tmp <- tempfile()
if (system2("typst-doc", c("--template", "scripts/reference.typ", "-o", tmp, inputs)))
    stop("Could not generate the R reference")
pages <- setdiff(list.files(tmp, pattern = "[.]typ$"), "index.typ")
stopifnot(length(pages) > 0)
index <- c('#set document(title: [R reference])',
    '#metadata((title: "Overview", summary: "Functions in tinysnapshot.")) <website-metadata>',
    "", "#title()", "")
for (page in pages) {
    lines <- readLines(file.path(tmp, page), warn = FALSE)
    title <- sub("^#let doc-title = ", "", grep("^#let doc-title = ", lines, value = TRUE))
    stopifnot(length(title) == 1L)
    name <- tools::file_path_sans_ext(page)
    index <- c(index, sprintf('/ #link("%s")[`%s()`]: #%s', paste0(name, ".html"), name, title))
    writeLines(c('#import "/.calepin/calepin.typ" as calepin',
        "#show: calepin.document", "#calepin.setup(eval: false, echo: true)", lines),
        file.path(out, page))
}
writeLines(index, file.path(out, "index.typ"))
stale <- setdiff(list.files(out, pattern = "[.]typ$"), c(pages, "index.typ"))
if (length(stale)) unlink(file.path(out, stale))
