#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [Plot snapshots])
#metadata((title: "Plot snapshots", summary: "Test base R and ggplot2 graphics and inspect a visual diff.")) <website-metadata>
#title()

= Save a reference

Place this code in `inst/tinytest/test-mileage.R`. For base graphics, pass
a function so that tinysnapshot can open the graphics device before drawing.

```r
library(tinytest)
using("tinysnapshot")

mileage <- function() {
    plot(mpg ~ wt, mtcars, pch = 19, col = "#126865",
         xlab = "Weight (1,000 lb)", ylab = "Miles per gallon")
}
expect_snapshot_plot(mileage, label = "mileage", device = "png")
```

Run the file from the package root. In a local interactive session, the
first run creates `inst/tinytest/_tinysnapshot/mileage.png` and reports a
failure. Review the image and run the file again to confirm the result.

```r
tinytest::run_test_file("inst/tinytest/test-mileage.R")
```

= Read a visual diff

Add a fitted line inside `mileage()`, just after `plot()`, and rerun the file.

```r
abline(lm(mpg ~ wt, mtcars), col = "#dc6330", lwd = 3)
```

Open `inst/tinytest/_tinysnapshot_review/mileage.png`. The default layout
shows the saved plot, the current plot, and a map of the changed pixels.

#image("/assets/review.png", alt: "The added line appears in orange in the middle panel and red in the difference panel.")

If the new line is intentional, delete only the old reference in
`_tinysnapshot`. Run the test once to save the new plot and again to verify it.
Commit the new reference with the code change. Keep the review image out of Git.

= Test a ggplot

Pass a ggplot object directly. Give each snapshot a unique label.
The default theme is `ggplot2::theme_test`. Supply a theme function to change it.

```r
library(ggplot2)
p <- ggplot(mtcars, aes(wt, mpg)) + geom_point()
expect_snapshot_plot(p, label = "mileage-gg", theme = theme_minimal)
```

= Compare existing files

Use #link("../reference/expect_equivalent_images.html")[`expect_equivalent_images()`]
when another program has already produced the images.

```r
expect_equivalent_images("current.png", "reference.png",
                         diffpath = "review.png")
```

See #link("../reference/expect_snapshot_plot.html")[`expect_snapshot_plot()`]
for tolerance and device settings, and #link("ci.html")[Reproducible plots]
for advice on running snapshots on different machines.
