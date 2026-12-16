# Fishing activity in and around Pacific Marine National Monuments

Analysis conducted by the Environmental Markets Lab (emLab) at UC Santa Barbara for the Pacific Islands Heritage Coalition (PIHC).

## Overview

An independent assessment, using public Global Fishing Watch (GFW) AIS data (January 2015 – September 2026), of fishing activity in and around:

- the Pacific Islands Heritage Marine National Monument (PIHMNM, formerly the Pacific Remote Islands MNM), including the April–August 2025 temporary reopening of its 50–200 nm band;
- the Rose Atoll Marine National Monument (RAMNM);
- the 2016 expansion of the Papahānaumokuākea Marine National Monument.

Research questions cover: purse seine and longline effort inside and outside the monuments; use of Pago Pago Harbor (American Samoa tuna cannery) and where vessels fished before arriving; other ports used by the US purse seine fleet, and potential transshipment; and Hawaiʻi longline effort relative to Papahānaumokuākea.

## Repository structure

```
pihc-mnm
├── data/                                 # Processed inputs; BigQuery tables and downloads documented in data/README.md
│   ├── boundaries/                       # Monument boundaries, EEZs, analysis areas
│   ├── bq/                               # Pipeline 01 downloads (gitignored)
│   └── derived/                          # Per-question files cut from them by pipelines 02 / 03 (gitignored)
├── r/                                    # Functions of the pipelines; r/01_boundaries.R builds data/boundaries/
├── sql/                                  # BigQuery SQL templates (glue placeholders), one per table or download
├── report/                               # Quarto book (rendered to docs/bq_gfw_analysis/)
├── figures/, tables/                     # Pipeline outputs (report/: named by report number; gitignored)
├── notes/                                # Decisions and checks, by date
├── _targets.yaml                         # targets projects and stores (stores live in Nextcloud)
├── _targets_00_gfwr_preliminary_analysis.R  # Pipeline 00: preliminary analysis with the free GFW API (slides)
├── _targets_01_data_pull.R               # Pipeline 01: BigQuery tables and downloads (data/bq/)
├── _targets_02_report.R                  # Pipeline 02: report figures, tables and the Quarto book
└── _targets_03_public_comment.R          # Pipeline 03: public comment figures and supplementary lists
```

Raw and large data live in the emLab Nextcloud project folder
(`emlab/projects/current-projects/pihc-mnm`, mounted at `/home/emlab/...` on the GRIT servers).

## Running

Requires R 4.6.1 and access to the `emlab-gcp` BigQuery project (pipeline 01 only).

1. Build the processed geofiles (standalone scripts, run as needed):
   ```bash
   Rscript r/01_boundaries.R
   ```
2. Pipeline 01, the BigQuery tables and the downloads in `data/bq/`. Every query is dry-run first and stops above its
   cost cap; the source tables are frozen (built only when missing):
   ```r
   targets::tar_make(script = "_targets_01_data_pull.R")
   ```
3. Pipelines 02 (report) and 03 (public comment), from the downloads (no BigQuery):
   ```r
   targets::tar_make(script = "_targets_02_report.R")
   targets::tar_make(script = "_targets_03_public_comment.R")
   ```
   With `PIHC_PROJ_DIR` set (a local project folder), pass the store explicitly, e.g.
   `store = file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/02_report")`.

## Data sources

- **Monument boundaries:** NOAA Office for Coastal Management (2026), Marine National Monuments (InPort 67101); the 2010 MPA Inventory (Stanford Earthworks qc867hr5185) for the pre-expansion layout.
- **EEZs:** Flanders Marine Institute (2023), Maritime Boundaries Geodatabase: World EEZ v12, marineregions.org (CC BY 4.0).
- **Fishing activity:** Global Fishing Watch AIS-based fishing effort, port visits and encounters.

## Reference code

Other emLab projects used as references for pulling and processing GFW data:

- [emlab-ucsb/ocean-ghg-bwbs](https://github.com/emlab-ucsb/ocean-ghg-bwbs)
- [emlab-ucsb/ocean-ghg-ct-ers](https://github.com/emlab-ucsb/ocean-ghg-ct-ers)
- [emlab-ucsb/ocean-ghg](https://github.com/emlab-ucsb/ocean-ghg)
- `highseas_fe_chris`: a local project, not on GitHub (`~/Documents/2024/work/emLab/GFW/R/highseas_fe_chris` on Pol's Mac).

## Contact

Environmental Markets Lab (emLab), UC Santa Barbara: Gavin McDonald (gmcdonald@ucsb.edu) and Pol Carbó-Mestre (pcarbomestre@ucsb.edu).
