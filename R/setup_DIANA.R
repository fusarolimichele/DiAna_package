#' Set Up DiAna Environment
#'
#' This function sets up the DiAna environment by creating necessary folders
#' and downloading the DiAna data up to the specified quarter
#' and DiAna dictionary together with the csv to link drugs with the ATC.
#'
#' @param quarter The quarter for which to set up the DiAna environment
#'                (default is "23Q1"). The ones available:
#'       \itemize{
#'                \item \emph{23Q1}
#'                }
#'        \itemize{
#'                \item \emph{23Q3}
#'                }
#'        \itemize{
#'                \item \emph{23Q4}
#'                }
#'        \itemize{
#'                \item \emph{24Q1}
#'                }
#'        \itemize{
#'                \item \emph{24Q2}
#'                }
#'        \itemize{
#'                \item \emph{24Q3}
#'                }
#'        \itemize{
#'                \item \emph{24Q4}
#'                }
#'        \itemize{
#'                \item \emph{25Q1}
#'                }
#'        \itemize{
#'                \item \emph{25Q2}
#'                }
#'        \itemize{
#'                \item \emph{25Q3}
#'                }
#'        \itemize{
#'                \item \emph{25Q4}
#'                }
#'
#' @param timeout The amount of time after which R stops a task if it is still unfinished.
#'                Default 100000It may be necessary to increase it in the case of a slow connection.
#'
#' @return None. The function sets up the environment and downloads data.
#'
#' @section Troubleshooting:
#' On some systems the extraction step can fail even though the zip file was
#' downloaded correctly. For example, `unzip` may report that it cannot find
#' or open the file. Common causes are an incomplete download (check that the
#' size of the zip file matches the one on OSF), synced or very long folder
#' paths (e.g., OneDrive), and R's built-in unzip, which can struggle with
#' very large archives. Because the function stops at this step, the files in
#' `external_sources` are not downloaded either. To finish the setup manually:
#' 1. Open the `data` folder of your project and extract `<quarter>.zip`
#'    (e.g., `24Q1.zip`) with your operating system or an archive tool
#'    such as 7-Zip. The result must be a folder `data/<quarter>/` that
#'    contains the `.rds` files (e.g., `data/24Q1/DRUG.rds`), not a
#'    nested `data/<quarter>/<quarter>/` folder.
#' 2. Delete the zip file and the `__MACOSX` folder, if there is one.
#' 3. Download the external sources by running:
#' ```
#' download.file("https://osf.io/download/b2p7k/",
#'   destfile = here::here("external_sources", "ATC_DiAna.csv"), mode = "wb")
#' download.file("https://osf.io/download/n2dgz/",
#'   destfile = here::here("external_sources", "DiAna_dictionary.csv"), mode = "wb")
#' download.file("https://osf.io/download/2tkf3/",
#'   destfile = here::here("external_sources", "Countries.csv"), mode = "wb")
#' ```
#' You can check the result with `file.exists(here::here("data", "24Q1", "DRUG.rds"))`.
#' @importFrom here here
#' @importFrom utils askYesNo download.file unzip
#' @export
#'
#' @examples
#' \dontrun{
#' # Set up DiAna environment for the default quarter
#' # Run only when needed to download the FAERS datasets for the first time
#' # and at new quarter updates.
#' setup_DiAna()
#' }
setup_DiAna <- function(quarter = "23Q1", timeout = 100000) {
  # Prompt the user for input
  user_input <- utils::askYesNo("To set up the DiAna folder,
                         internet connection is needed to download almost 2GB of data.
                         Do you want to proceed? (yes/no): ")
  if (user_input == TRUE) {
    options(timeout = max(timeout, getOption("timeout")))
    dir.create(paste0(here::here(), "/data"))
    dir.create(paste0(here::here(), "/projects"))
    dir.create(paste0(here::here(), "/external_sources"))
    # URL for the DiAna zip file
    if (!quarter %in% c("23Q1", "23Q3", "23Q4", "24Q1", "24Q2", "24Q3", "24Q4", "25Q1", "25Q2", "25Q3", "25Q4")) {
      stop("The quarter required is not available on the DiAna OSF")
    } else if (quarter == "23Q1") {
      DiAna_url <- "https://osf.io/download/epkqf/"
    } else if (quarter == "23Q3") {
      DiAna_url <- "https://osf.io/download/mb9wj/"
    } else if (quarter == "23Q4") {
      DiAna_url <- "https://osf.io/download/q3jyd/"
    } else if (quarter == "24Q1") {
      DiAna_url <- "https://osf.io/download/7rfgz/"
    } else if (quarter == "24Q2") {
      DiAna_url <- "https://osf.io/download/mw5z6/"
    } else if (quarter == "24Q3") {
      DiAna_url <- "https://osf.io/download/pg54x/"
    } else if (quarter == "24Q4") {
      DiAna_url <- "https://osf.io/download/w2khx/"
    } else if (quarter == "25Q1") {
      DiAna_url <- "https://osf.io/download/we635/"
    } else if (quarter == "25Q2") {
      DiAna_url <- "https://osf.io/download/f9cra/"
    } else if (quarter == "25Q3") {
      DiAna_url <- "https://osf.io/download/g5fkv/"
    } else if (quarter == "25Q4") {
      DiAna_url <- "https://osf.io/download/sjyn4/"
    }

    # Download and extract DiAna data
    zip_path <- paste0(here::here(), "/data/", quarter, ".zip")
    utils::download.file(DiAna_url, destfile = zip_path, mode = "wb")
    utils::unzip(zip_path, exdir = paste0(here::here(), "/data/"))
    file.remove(zip_path)
    # Remove __MACOSX folder if it exists
    macosx_folder <- paste0(here::here(), "/data/", "__MACOSX")
    if (file.exists(macosx_folder)) {
      unlink(macosx_folder, recursive = TRUE)
    }
    utils::download.file("https://osf.io/download/b2p7k/",
      destfile = paste0(here::here(), "/external_sources/ATC_DiAna.csv"),
      mode = "wb"
    )
    utils::download.file("https://osf.io/download/n2dgz/",
      destfile = paste0(here::here(), "/external_sources/DiAna_dictionary.csv"),
      mode = "wb"
    )
    utils::download.file("https://osf.io/download/2tkf3/",
      destfile = paste0(here::here(), "/external_sources/Countries.csv"),
      mode = "wb"
    )
  }
}
