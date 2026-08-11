# ONT FAST5 Basecalling Pipeline (Nextflow + AWS Batch)

## Summary

A reusable, containerized Nextflow pipeline that takes a directory of legacy Oxford Nanopore FAST5 files, converts them to POD5, basecalls with Dorado (HAC model, R10.4.1 chemistry), demultiplexes by barcode (EXP-NBD196, 96 barcodes), and generates per-barcode QC reports (NanoPlot). Designed to run on AWS Batch with dual GPU/CPU profiles.

**Chemistry**: FLO-MIN114 (R10.4.1) + SQK-LSK114 (Ligation Sequencing Kit DNA) + EXP-NBD196 (Native Barcoding Expansion 1-96).

**Critical constraint**: Dorado v1.0.0+ removed native FAST5 input support entirely [13]. FAST5 must be converted to POD5 before basecalling. This is also a major performance win (~50× faster basecalling from POD5 vs FAST5) [19].

---

## Pipeline Architecture

Four processes, each containerized and mapped to appropriate AWS Batch compute:

```
FAST5_DIR ──► [1] FAST5_TO_POD5 ──► [2] BASECALL ──► [3] DEMUX ──► [4] QC
                 (CPU)               (GPU/CPU)       (CPU)       (CPU)
                                      │
                                 calls.bam (untrimmed, barcodes preserved)
                                      │
                                 per-barcode BAM + FASTQ
                                      │
                                 NanoPlot reports per barcode + overall
```

### Process 1: FAST5_TO_POD5 (CPU)

Converts legacy FAST5 to POD5 format. Handles both single-read and multi-read FAST5.

- **Single-read FAST5 detection**: If input files contain one read each (common in pre-2018 data), first merge to multi-read FAST5 using `ont_fast5_api`'s `single_to_multi_fast5`, then convert. Detection: count reads in a sample file via `h5py`; if 1 read, treat all as single-read.
- **Conversion command**: `pod5 convert fast5 *.fast5 --output output.pod5 --threads ${task.cpus} --recursive` [21, 22]
- **Batching**: Large FAST5 directories (>~500 files) are split into batches to avoid the known pod5 multiprocessing performance degradation with many input files [30]. Each batch produces one POD5 file. Batches are then basecalled independently (fan-out).
- **Validation**: After conversion, verify read count: `pod5 inspect output.pod5` to confirm reads were transferred. Fail process if read count is zero.

### Process 2: BASECALL (GPU preferred, CPU fallback)

Basecalls POD5 with Dorado HAC model. Outputs untrimmed BAM (barcodes preserved for demux).

- **Dorado version**: Latest release (v1.0.0+), which requires POD5 input [13].
- **Model**: `dna_r10.4.1_e8.2_400bps_hac` (R10.4.1, 400bps, e8.2 chemistry, high-accuracy). Specified explicitly to avoid auto-detection issues with converted POD5 metadata. Configurable via parameter.
- **Command**: `dorado basecaller ${params.model} pod5s/ --no-trim ${modbase_flag} --device ${device} > calls.bam`
  - `--no-trim` is **mandatory**: preserves barcodes so `dorado demux` can classify them downstream. Trimming during basecall + re-classifying during demux is the #1 cause of "all reads unclassified" errors [10].
  - `${modbase_flag}`: empty by default; `--modified-bases 5mCG_5hmCG` when `params.modified_bases` is enabled.
  - `${device}`: `cuda:all` (GPU profile) or `cpu` (CPU profile).
- **Output**: Single unsorted BAM per batch (Dorado outputs unsorted BAM by default).
- **GPU profile**: Runs on p3/g4dn instances. Dorado auto-detects GPU memory and sets batch size.
- **CPU profile**: Runs on c5/m5 instances. Only practical for the `fast` model tier or small datasets; HAC on CPU is ~50–100× slower.

### Process 3: DEMUX (CPU)

Demultiplexes the basecalled BAM by barcode using Dorado's `demux` subcommand.

- **Command**: `dorado demux --kit-name EXP-NBD196 --output-dir demux_out/ --emit-fastq --emit-sam calls.bam` [1]
  - `--kit-name EXP-NBD196`: confirmed valid Dorado barcode kit [1, 31].
  - `--emit-fastq`: produces per-barcode FASTQ files.
  - `--emit-sam`: also produces per-barcode SAM (preserves full basecall data including quality and modbase tags).
  - No `--no-classify`: demux performs the classification here (basecall was run with `--no-trim`).
  - Optional `--barcode-both-ends`: stricter classification (reduces misclassification at cost of more unclassified reads). Exposed as parameter, default off.
- **Output structure**: `demux_out/barcode01/`, `demux_out/barcode02/`, ..., `demux_out/unclassified/` — each containing FASTQ + SAM files.
- **Summary**: Dorado emits a `barcoding_summary.txt` at the output root with per-read barcode assignments.
- **Merge**: If basecalling was batched, merge per-batch demux outputs per barcode (concatenate FASTQ, merge SAM→sorted BAM with samtools).

### Process 4: QC (CPU)

Generates QC reports per barcode and overall using NanoPlot.

- **Per-barcode QC**: `NanoPlot --fastq barcodeNN.fastq --outdir qc/barcodeNN/` for each barcode with reads.
- **Overall QC**: `NanoPlot --fastq all_reads.fastq --outdir qc/overall/` on the combined read set.
- **Outputs**: HTML reports, static plots (length distribution, quality distribution, yield), summary stats TSV.
- **MultiQC** (optional): Aggregate NanoPlot stats across all barcodes into a single report. `multiqc qc/ -o multiqc_report/`.

---

## Nextflow Configuration

### Parameters (`nextflow.config` + `params`)

| Parameter | Default | Description |
|-----------|---------|-------------|
| `fast5_dir` | (required) | S3 path or local dir containing FAST5 files |
| `outdir` | `results` | Output directory (S3 path for AWS Batch) |
| `model` | `dna_r10.4.1_e8.2_400bps_hac` | Dorado model name |
| `barcode_kit` | `EXP-NBD196` | Demux barcode kit |
| `modified_bases` | `""` (off) | Modbase spec, e.g. `5mCG_5hmCG` |
| `barcode_both_ends` | `false` | Strict dual-end barcode classification |
| `min_read_length` | `0` (no filter) | Optional post-demux read length filter |
| `batch_size` | `400` | Max FAST5 files per conversion batch |
| `single_read_fast5` | `auto` | `auto`/`true`/`false` — whether to merge single-read FAST5 first |
| `run_qc` | `true` | Enable/disable QC process |
| `run_multiqc` | `true` | Enable/disable MultiQC aggregation |

### Profiles

**`gpu` profile** (default for HAC/Sup):
- `process.executor = 'awsbatch'`
- BASECALL process: `awsbatch` GPU queue, container with CUDA + Dorado
- Other processes: `awsbatch` CPU queue
- Instance types: p3.2xlarge (V100, 16GB) or g4dn.xlarge (T4, 16GB) for basecalling; c5.4xlarge for CPU processes

**`cpu` profile** (fallback):
- All processes on CPU `awsbatch` queue
- BASECALL: `--device cpu`, use `fast` model for usable speed
- Instance types: c5.4xlarge or m5.4xlarge

**`local` profile** (development/testing):
- `process.executor = 'local'`
- For testing on a single machine with small data

### Containers

Three container images (built and pushed to ECR):

1. **`dorado-gpu`**: Ubuntu base + CUDA 12 + Dorado binary (latest release). Used by BASECALL in GPU profile.
2. **`dorado-cpu`**: Ubuntu base + Dorado CPU build. Used by BASECALL in CPU profile.
3. **`ont-tools`**: Python base + `pod5` + `ont_fast5_api` + `nanoplot` + `samtools` + `multiqc`. Used by FAST5_TO_POD5, DEMUX, QC.

Dorado does not publish official containers; we build from the release binaries (`dorado-<ver>-linux-x64.tar.gz` or GPU variant).

### AWS Batch Setup Requirements

The plan includes a `docs/aws-batch-setup.md` with:
- GPU-enabled AMI (Amazon ECS-optimized Amazon Linux 2 with NVIDIA drivers, or custom AMI with CUDA)
- Two Batch compute environments: `gpu-queue` (p3/g4dn) and `cpu-queue` (c5/m5)
- IAM roles: `ecsTaskExecutionRole` with S3 read/write to input/output buckets
- Nextflow AWS config: `aws.accessKey`/`secretKey` or IAM instance role; `aws.region`; `aws.batch.cliPath`
- S3 buckets: input bucket (FAST5), output bucket (results), work bucket (Nextflow scratch/intermediate)

---

## Compute / Resource Estimates

Based on typical ONT R10.4.1 runs and documented Dorado benchmarks:

| Process | Compute | Throughput | Est. time (1M reads) | Est. time (50M reads) |
|---------|---------|------------|----------------------|-----------------------|
| FAST5→POD5 | CPU, 4 vCPU | ~7,000 reads/s [30] | ~2.5 min | ~2 h (parallelizable across batches) |
| Basecall HAC | 1× V100 GPU | ~2–3M reads/h [19] | ~20–30 min | ~17–25 h (use multiple GPU instances) |
| Basecall HAC | CPU, 8 vCPU | ~20–40k reads/h | ~25–50 h | impractical |
| Demux | CPU, 4 vCPU | >10M reads/h | <1 min | ~5 min |
| NanoPlot | CPU, 2 vCPU | ~1M reads/min | ~1 min | ~50 min |

**Recommendations**:
- For runs >10M reads, use the GPU profile with multiple Batch jobs (fan-out basecalling per POD5 batch).
- For runs <1M reads or quick QC, CPU profile with `fast` model is viable.
- FAST5→POD5 conversion should be batched and parallelized across CPU instances for large datasets.

---

## Testing & Acceptance Criteria

1. **Unit test (local profile)**: Run on a small synthetic FAST5 dataset (10–100 reads, generated or downloaded from ONT test data). Verify:
   - POD5 conversion produces non-empty output with correct read count.
   - Basecall BAM contains expected number of reads with quality scores.
   - Demux produces barcode directories with reads (if synthetic data has barcodes) or all reads in `unclassified` (if unbarcoded).
   - NanoPlot generates HTML report without error.

2. **Integration test (AWS Batch, GPU profile)**: Run on a small real FAST5 dataset (~10k reads). Verify end-to-end on AWS Batch, check S3 outputs.

3. **Validation checks built into pipeline**:
   - FAST5_TO_POD5: assert output POD5 read count > 0; log conversion warnings (corrupt files are skipped by default, not fatal).
   - BASECALL: assert BAM has reads; check Dorado stderr for model download/load errors.
   - DEMUX: log per-barcode read counts; warn if >90% reads are unclassified (common misconfiguration signal).
   - QC: assert NanoPlot HTML files exist and are non-empty.

4. **Reproducibility**: Pin Dorado version, pod5 version, NanoPlot version in container images. Model version is explicit in the parameter.

---

## Assumptions

1. **FAST5 data is R10.4.1 chemistry** (FLO-MIN114 + SQK-LSK114), as specified by the user. The model `dna_r10.4.1_e8.2_400bps_hac` is selected accordingly. If the actual FAST5 metadata indicates different chemistry, the model parameter must be changed.
2. **EXP-NBD196 barcode kit** is correct for this data. Note: EXP-NBD196 is historically paired with R9.4.1/SQK-LSK109, but the barcode sequences (NB01–96) are chemistry-independent and Dorado supports EXP-NBD196 explicitly [1]. If classification rates are poor, consider whether the actual kit might be SQK-NBD114-96 (the R10.4.1-era native barcoding kit).
3. **No alignment** is performed (scope: basecall + demux + QC only). Alignment can be added later as an optional process.
4. **AWS Batch GPU environment** will be provisioned by the user. The pipeline includes setup guidance but does not provision infrastructure itself.
5. **Dorado v1.0.0+** is used (no native FAST5 support); FAST5→POD5 conversion is a mandatory first step.
6. **Single-read FAST5** is handled automatically (detected and merged before POD5 conversion).
7. **Modified bases** are off by default; enabling adds `--modified-bases` to the basecall command and increases runtime ~2–5×.
