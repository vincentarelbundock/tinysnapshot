rm(list = ls())
OSes <- c("Linux")
options(width = 10000)
options(tinysnapshot_os = OSes)
# Allow for antialiasing noise. Deliberately wrong plots differ by much more.
# Some ImageMagick builds report the number of different pixels, others their
# share. All 100 pixels differ here, so the distance is either 100 or 1.
all_differ <- magick::image_compare_dist(
  magick::image_blank(10, 10, "black"),
  magick::image_blank(10, 10, "white"),
  metric = "AE"
)$distortion
options(tinysnapshot_tol = if (all_differ > 1) 200 else 0.001)

ON_CRAN <- !identical(Sys.getenv("NOT_CRAN"), "true")
BAD_OS <- !Sys.info()[["sysname"]] %in% OSes
SKIP <- ON_CRAN || BAD_OS

# Fonts vary across machines, so the plots in these tests contain no text.
base_plot <- function(x, y) {
  plot(x, y, ann = FALSE, axes = FALSE)
  axis(1, labels = FALSE)
  axis(2, labels = FALSE)
  box()
}
no_text <- function() {
  list(
    ggplot2::scale_x_continuous(name = NULL, labels = NULL),
    ggplot2::scale_y_continuous(name = NULL, labels = NULL)
  )
}
