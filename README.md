# Fishing activity in and around Pacific Marine National Monuments

Analysis conducted by the Environmental Markets Lab (emLab) at UC Santa Barbara for the Pacific Islands Heritage Coalition (PIHC). See methods and results in the project [notebook](https://emlab-ucsb.github.io/pihc-mnm/).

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
├── report/                               # Quarto book (rendered to docs/, served by GitHub Pages)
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

## Contact

Environmental Markets Lab (emLab), UC Santa Barbara: Gavin McDonald (gmcdonald@ucsb.edu) and Pol Carbó-Mestre (pcarbomestre@ucsb.edu).
