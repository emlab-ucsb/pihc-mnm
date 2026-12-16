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
├── data/                      # Small processed inputs (see data/README.md)
│   └── boundaries/            # Monument boundaries, old and new layouts
├── r/
│   ├── 01_boundaries.R        # Standalone: builds data/boundaries/ from the raw Nextcloud files
│   └── functions.R            # Helpers for the targets pipelines (BigQuery upload/query/download)
├── sql/                       # BigQuery SQL templates (glue placeholders)
├── _targets.yaml              # targets projects and stores (stores live in Nextcloud)
└── _targets_01_data_pull.R    # Pipeline: upload geodata to BigQuery, run GFW queries, download results
```

Raw and large data live in the emLab Nextcloud project folder
(`emlab/projects/current-projects/pihc-mnm`, mounted at `/home/emlab/...` on the GRIT servers).

## Running

Requires R 4.6.1 and access to the `emlab-gcp` BigQuery project.

1. Build the processed geofiles (standalone scripts, run as needed):
   ```bash
   Rscript r/01_boundaries.R
   ```
2. Run the data pull pipeline (uploads geodata to `emlab-gcp.pihc_mnm` and runs the queries):
   ```r
   targets::tar_make(script = "_targets_01_data_pull.R")
   ```
   Every query is dry-run first and stops if it would scan more than 10 GB.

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
