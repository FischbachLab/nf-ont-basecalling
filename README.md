# ONT FAST5 Basecalling Pipeline

A reusable Nextflow pipeline for basecalling legacy Oxford Nanopore FAST5 data,
demultiplexing by barcode, and generating per-barcode QC reports. Designed to
run on AWS Batch with GPU or CPU compute.

## Overview

```
FAST5 ──► FAST5_TO_POD5 ──► BASECALL ──► MERGE_BAMS ──► DEMUX ──► QC
          (CPU, batched)    (GPU/CPU)    (CPU)         (CPU)    (CPU)
```

| Stage | Tool | Purpose |
|-------|------|---------|
| FAST5_TO_POD5 | `pod5 convert fast5` | Convert legacy FAST5 to POD5 (required by Dorado v1.0+) |
| BASECALL | `dorado basecaller` | Basecall with HAC model, `--no-trim` to preserve barcodes |
| MERGE_BAMS | `samtools merge` | Combine per-batch BAMs into one |
| DEMUX | `dorado demux` | Demultiplex by barcode kit (EXP-NBD196) |
| QC | `NanoPlot` + `MultiQC` | Per-barcode and overall QC reports |

**Chemistry**: FLO-MIN114 (R10.4.1) + SQK-LSK114 + EXP-NBD196 (96 barcodes)

## Quick Start

```bash
# Local test (CPU, synthetic data)
./test/run_test.sh
aws batch submit-job \
    --job-name nf-ont-MITI002-gpu \
    --job-queue priority-maf-pipelines \
    --job-definition nextflow-production \
    --container-overrides command="s3://nextflow-pipelines/nf-ont-basecalling, \
    "--fast5_dir", "s3://nextflow-pipelines/nf-ont-basecalling/test/data/fast5/", \
    "--outdir", "s3://genomics-workflow-core/Results/ONT-basecalling/test", \
    "-profile", "gpu" "

# AWS Batch (GPU, FAST5 input — converts to POD5 first)
aws batch submit-job \
    --job-name nf-ont-MITI002-gpu \
    --job-queue priority-maf-pipelines \
    --job-definition nextflow-production \
    --container-overrides command="s3://nextflow-pipelines/nf-ont-basecalling, \
    "--fast5_dir", "s3://maf-sequencing/nanopore/MITI/20260720_M102-WGS_FBH11476/LM088-RCB001/20260720_0551_MC-114227_FBH11476_3f6e916f/fast5/", \
    "--outdir", "s3://genomics-workflow-core/Results/ONT-basecalling/MITI-102/20260720_M102-WGS_FBH11476", \
    "-profile", "gpu" "


# AWS Batch (GPU, POD5 input — skips conversion)
nextflow run main.nf \
    --fast5_dir s3://my-bucket/run001/pod5/ \
    --input_format pod5 \
    --outdir s3://my-bucket/run001/results/ \
    -profile gpu 
  

# AWS Batch (CPU fallback, use fast model)
nextflow run main.nf \
    --fast5_dir s3://my-bucket/run001/fast5/ \
    --outdir s3://my-bucket/run001/results/ \
    --model dna_r10.4.1_e8.2_400bps_fast \
    -profile cpu \
    -work-dir s3://my-work-bucket/run001/
```

See `docs/aws-batch-setup.md` for full infrastructure setup (AMI, ECR, IAM, Batch queues).

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `--fast5_dir` | *(required)* | Path or S3 URI to input directory (FAST5 or POD5) |
| `--input_format` | `fast5` | Input format: `fast5` (converts to POD5 first) or `pod5` (skips conversion) |
| `--outdir` | `results` | Output directory (S3 path for AWS Batch) |
| `--model` | `dna_r10.4.1_e8.2_400bps_hac` | Dorado model name |
| `--barcode_kit` | `EXP-NBD196` | Demux barcode kit |
| `--modified_bases` | `""` (off) | Modbase spec, e.g. `5mCG_5hmCG` |
| `--barcode_both_ends` | `false` | Strict dual-end barcode classification |
| `--batch_size` | `400` | Max FAST5 files per conversion job |
| `--flowcell` | `FLO-MIN114` | Flow cell (for single-read FAST5 merging) |
| `--kit` | `SQK-LSK114` | Sequencing kit (for single-read FAST5 merging) |
| `--save_pod5` | `false` | Publish intermediate POD5 files |
| `--save_bam` | `false` | Publish intermediate per-batch BAM files |
| `--run_qc` | `true` | Enable QC process |
| `--run_multiqc` | `true` | Enable MultiQC aggregation |

### Profiles

| Profile | Executor | Basecall device | Use case |
|---------|----------|-----------------|----------|
| `gpu` | awsbatch | `cuda:all` | HAC/Sup models on p3/g4dn instances (default) |
| `cpu` | awsbatch | `cpu` | Fallback; use `fast` model for usable speed |
| `local` | local | `cpu` | Development and testing on a single machine |
| `test` | local | `cpu` | CI with minimal resources |

## Output File Structure

All outputs are published under `--outdir` (defaults to `results/`):

```
<outdir>/
│
├── demux/                                    # Demultiplexed reads (always published)
│   ├── barcoding_summary.txt                 # Per-read barcode assignments (TSV)
│   ├── barcode01_<basename>.fastq.gz         # Per-barcode compressed FASTQ
│   ├── barcode01_<basename>.sam              # Per-barcode SAM (preserves modbase tags)
│   ├── barcode02_<basename>.fastq.gz
│   ├── barcode02_<basename>.sam
│   ├── ...
│   ├── barcode96_<basename>.fastq.gz
│   ├── barcode96_<basename>.sam
│   └── unclassified_<basename>.fastq.gz      # Reads that failed barcode classification
│
├── qc/                                       # NanoPlot QC reports
│   ├── NanoPlot_barcode01/                   # Per-barcode QC
│   │   ├── NanoPlot-report.html              # Interactive HTML report
│   │   ├── NanoStats.txt                     # Summary statistics
│   │   ├── Length_distribution.html          # Read length distribution
│   │   ├── Quality_distribution.html         # Read quality distribution
│   │   ├── Yield_by_length.html              # Cumulative yield plot
│   │   ├── Non_weighted_length_histogram.png # Static length histogram
│   │   ├── LengthvsQualityScatterPlot_dot.html  # Length vs quality scatter
│   │   └── Log_length_histogram.png          # Log-scale length histogram
│   ├── NanoPlot_barcode02/
│   ├── ...
│   ├── NanoPlot_barcode96/
│   ├── NanoPlot_unclassified/
│   └── NanoPlot_overall/                     # QC on all reads combined
│       ├── NanoPlot-report.html
│       ├── NanoStats.txt
│       └── ...
│
├── multiqc/                                  # MultiQC aggregation (if --run_multiqc)
│   └── multiqc_report.html                   # Cross-barcode summary report
│
├── pod5/                                     # Intermediate POD5 (only if --save_pod5)
│   ├── batch_1.pod5
│   ├── batch_2.pod5
│   └── ...
│
└── bam/                                      # Intermediate per-batch BAMs (only if --save_bam)
    ├── batch_1.bam
    ├── batch_2.bam
    └── ...
```

### Key output files

| File | Format | Description |
|------|--------|-------------|
| `demux/barcoding_summary.txt` | TSV | One row per read: read_id, barcode, barcode_score |
| `demux/barcodeNN_*.fastq.gz` | FASTQ (gzipped) | Demultiplexed reads per barcode, ready for downstream analysis |
| `demux/barcodeNN_*.sam` | SAM | Same reads with full basecall data (quality, modbase tags if enabled) |
| `demux/unclassified_*.fastq.gz` | FASTQ (gzipped) | Reads that did not match any barcode |
| `qc/NanoPlot_<barcode>/NanoPlot-report.html` | HTML | Interactive QC report per barcode |
| `qc/NanoPlot_overall/NanoPlot-report.html` | HTML | QC report for all reads combined |
| `multiqc/multiqc_report.html` | HTML | Aggregated QC across all barcodes |

### Barcode naming

Dorado names barcodes as `barcode01` through `barcode96` (zero-padded to 2 digits)
for EXP-NBD196. Reads that fail classification are placed in `unclassified/`.
The pipeline prefixes each output file with its barcode name (e.g.,
`barcode01_calls.fastq.gz`) so files are self-describing when flattened.

## Containers

Three container images are required (Dockerfiles in `containers/`):

| Container | Used by | Contents |
|-----------|---------|----------|
| `dorado-gpu` | BASECALL (gpu profile) | CUDA 12 + Dorado binary |
| `dorado-cpu` | BASECALL (cpu/local profile) | Ubuntu + Dorado CPU build |
| `ont-tools` | FAST5_TO_POD5, DEMUX, QC | pod5, ont_fast5_api, NanoPlot, samtools, MultiQC |

Build and push instructions are in `docs/aws-batch-setup.md`.

## Testing

```bash
# Generate synthetic FAST5 data and run end-to-end
./test/run_test.sh

# Or generate test data manually
python3 test/generate_test_fast5.py --output test/data/fast5 --num-reads 20

# Run pipeline on test data
nextflow run main.nf \
    --fast5_dir test/data/fast5 \
    --outdir test/output \
    -profile test
```

The synthetic FAST5 generator creates valid multi-read FAST5 files with random
noise signal. Basecalling will produce low-quality reads (expected for a
structural test — the signal is not real DNA).

## Notes

- **Dorado v1.0.0+ removed FAST5 support.** FAST5→POD5 conversion is a
  mandatory first step. This also improves basecalling throughput ~50×.
- **`--no-trim` during basecall is critical.** Trimming barcodes during
  basecall and then re-classifying during demux causes most reads to be
  unclassified. The pipeline preserves barcodes and lets `dorado demux`
  do the classification.
- **EXP-NBD196** is historically paired with R9.4.1 chemistry, but the
  barcode sequences are chemistry-independent and Dorado supports it
  explicitly. If classification rates are poor on real data, consider
  whether the actual kit might be SQK-NBD114-96 (R10.4.1-era kit).
- **Single-read FAST5** (one read per file, common in pre-2018 data) is
  detected automatically and merged to multi-read format before conversion.
- **Modified bases** are off by default. Enable with
  `--modified_bases 5mCG_5hmCG` (adds ~2–5× to basecalling runtime).
