# Set Up DiAna Environment

This function sets up the DiAna environment by creating necessary
folders and downloading the DiAna data up to the specified quarter and
DiAna dictionary together with the csv to link drugs with the ATC.

## Usage

``` r
setup_DiAna(quarter = "25Q4", timeout = 1e+05)
```

## Arguments

- quarter:

  The quarter for which to set up the DiAna environment (default is
  "25Q4"). The ones available: 23Q1, 23Q3, 23Q4, 24Q1, 24Q2, 24Q3, 24Q4,
  25Q1, 25Q2, 25Q3, 25Q4.

- timeout:

  The amount of time, in seconds, after which R stops a download if it
  is still unfinished. Default 100000. It may be necessary to increase
  it in the case of a slow connection. The previous value of the
  `timeout` option is restored when the function ends.

## Value

None. The function sets up the environment and downloads data.

## Troubleshooting

On some systems the extraction step can fail even though the zip file
was downloaded correctly. For example, `unzip` may report that it cannot
find or open the file. Common causes are an incomplete download (check
that the size of the zip file matches the one on OSF), synced or very
long folder paths (e.g., OneDrive), and R's built-in unzip, which can
struggle with very large archives. Because the function stops at this
step, the files in `external_sources` are not downloaded either. To
finish the setup manually:

1.  Open the `data` folder of your project and extract `<quarter>.zip`
    (e.g., `24Q1.zip`) with your operating system or an archive tool
    such as 7-Zip. The result must be a folder `data/<quarter>/` that
    contains the `.rds` files (e.g., `data/24Q1/DRUG.rds`), not a nested
    `data/<quarter>/<quarter>/` folder.

2.  Delete the zip file and the `__MACOSX` folder, if there is one.

3.  Download the external sources by running:

    download.file("https://osf.io/download/b2p7k/",
      destfile = here::here("external_sources", "ATC_DiAna.csv"), mode = "wb")
    download.file("https://osf.io/download/svmdn/",
      destfile = here::here("external_sources", "DiAna_dictionary.csv"), mode = "wb")
    download.file("https://osf.io/download/2tkf3/",
      destfile = here::here("external_sources", "Countries.csv"), mode = "wb")

You can check the result with
`file.exists(here::here("data", "24Q1", "DRUG.rds"))`.

## Examples

``` r
if (FALSE) { # \dontrun{
# Set up DiAna environment for the default quarter
# Run only when needed to download the FAERS datasets for the first time
# and at new quarter updates.
setup_DiAna()
} # }
```
