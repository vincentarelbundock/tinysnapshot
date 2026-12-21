local_edition(2)
context("older style")
test_that("legacy", {
    expect_identical(edition_get(), 2L)
    expect_that(value(14), equals(14))
})
