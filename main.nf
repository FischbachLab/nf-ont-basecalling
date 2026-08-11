#!/usr/bin/env nextflow

/*
 * ONT FAST5 Basecalling Pipeline
 * ==============================
 * Converts legacy FAST5 -> POD5 (or accepts POD5 directly), basecalls with
 * Dorado (HAC, R10.4.1), demultiplexes by barcode (EXP-NBD196), and
 * generates per-barcode QC.
 *
 * Chemistry: FLO-MIN114 (R10.4.1) + SQK-LSK114 + EXP-NBD196
 *
 * Pipeline architecture (parallel demux):
 *
 *   BASECALL_1 → DEMUX_1 ─┐
 *   BASECALL_2 → DEMUX_2 ─┤→ MERGE_FASTQ → QC
 *   BASECALL_3 → DEMUX_3 ─┘
 *
 * Each basecall batch triggers an independent demux job. FASTQ files are
 * then grouped by barcode and merged before QC.
 *
 * Usage:
 *   # FAST5 input (converts to POD5 first)
 *   nextflow run main.nf --fast5_dir s3://bucket/fast5/ -profile gpu
 *
 *   # POD5 input (skips conversion)
 *   nextflow run main.nf --fast5_dir s3://bucket/pod5/ --input_format pod5 -profile gpu
 *
 * Author: Xiandong Meng / Biomni
 */

nextflow.enable.dsl = 2

// ---------------------------------------------------------------------------
// Workflow
// ---------------------------------------------------------------------------

workflow {

    log.info """
    =========================================
    ONT FAST5 Basecalling Pipeline
    =========================================
    Input dir     : ${params.fast5_dir}
    Input format  : ${params.input_format}
    Output dir    : ${params.outdir}
    Profile       : ${workflow.profile}
    Model         : ${params.model}
    Barcode kit   : ${params.barcode_kit}
    Modified bases: ${params.modified_bases ?: 'off'}
    Batch size    : ${params.batch_size} files per batch
    Device        : ${params.device}
    =========================================
    """.stripIndent()

    if (!params.fast5_dir) {
        error "Missing required parameter: --fast5_dir (path or S3 URI to input directory)"
    }

    // Helper scripts (passed as process inputs for portability)
    def detect_script   = file("${projectDir}/bin/detect_single_read_fast5.py")
    def validate_script = file("${projectDir}/bin/validate_pod5.py")
    def check_script    = file("${projectDir}/bin/check_demux_rates.py")

    // --- Stage 1: Get POD5 files ---
    // If input is FAST5, convert to POD5. If input is already POD5, pass through.
    def pod5_channel

    if (params.input_format == 'pod5') {

        // --- POD5 input: skip conversion, batch directly ---
        log.info "Input format is POD5 — skipping FAST5 conversion."
        pod5_channel = channel.fromPath("${params.fast5_dir}/*.pod5", type: 'file', maxDepth: 5)
            .map { f -> tuple("pod5_${f.name}", f) }

    } else {

        // --- FAST5 input: convert to POD5 (CPU, parallel per batch) ---
        log.info "Input format is FAST5 — converting to POD5 first."
        def fast5_batches = channel.fromPath("${params.fast5_dir}/*.fast5", type: 'file', maxDepth: 5)
            .collate(params.batch_size)

        FAST5_TO_POD5(fast5_batches, detect_script, validate_script)
        pod5_channel = FAST5_TO_POD5.out.pod5
    }

    // --- Stage 2: Basecall POD5 -> BAM (GPU or CPU, parallel per batch) ---
    BASECALL(pod5_channel)

    // --- Stage 3: Demux each batch independently (parallel) ---
    // Each BASECALL output triggers its own DEMUX job — no waiting for
    // all batches to finish.
    DEMUX(BASECALL.out.bam, check_script)

    // --- Stage 4: Merge per-batch FASTQ by barcode ---
    // DEMUX emits: tuple(batch_id, [batch_id_barcode01.fastq.gz, ...])
    // flatMap separates each (batch_id, fastq_file) pair, then we extract
    // the barcode from the filename and groupTuple by barcode.
    DEMUX.out.fastq_files
        .flatMap { batch_id, fastq_list ->
            def prefix = batch_id + '_'
            fastq_list.collect { f ->
                def bc = f.name.toString()
                    .replaceFirst("^${prefix}", '')
                    .replaceFirst(/\.fastq\.gz$/, '')
                tuple(bc, f)
            }
        }
        .groupTuple()
        .set { per_barcode_fastq }

    MERGE_FASTQ(per_barcode_fastq)

    // --- Stage 5: QC per barcode (CPU) ---
    if (params.run_qc) {
        QC(MERGE_FASTQ.out.merged_fastq)
        OVERALL_QC(MERGE_FASTQ.out.merged_fastq.map { _bc, f -> f }.collect())

        if (params.run_multiqc) {
            MULTIQC(QC.out.nanoplot_reports.collect())
        }
    }
}

// ---------------------------------------------------------------------------
// Include process modules
// ---------------------------------------------------------------------------

include { FAST5_TO_POD5 } from './modules/fast5_to_pod5.nf'
include { BASECALL       } from './modules/basecall.nf'
include { DEMUX          } from './modules/demux.nf'
include { MERGE_FASTQ    } from './modules/merge_fastq.nf'
include { QC; OVERALL_QC; MULTIQC } from './modules/qc.nf'
