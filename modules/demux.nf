/*
 * DEMUX
 * =====
 * Demultiplexes a single batch BAM by barcode using Dorado demux.
 * Produces per-barcode FASTQ (gzipped) with batch-prefixed names.
 *
 * Runs per-batch in parallel — each BASECALL output triggers an
 * independent DEMUX job. FASTQ files are merged downstream by
 * MERGE_FASTQ.
 *
 * Basecall was run with --no-trim, so barcodes are preserved and
 * demux performs the classification here.
 *
 * Input:  tuple val(batch_id), path(bam_file)
 *         path(check_script) - demux rate checker script
 * Output: tuple val(barcode), path("${batch_id}_${barcode}.fastq.gz")
 *         path("barcoding_summary.txt") - per-read barcode assignments
 */

process DEMUX {

    tag "demux_${batch_id}"
    label 'dorado_cpu'   // needs Dorado binary, runs on CPU (no GPU needed)

    input:
    tuple val(batch_id), path(bam_file)
    path check_script

    output:
    tuple val(batch_id), path("*.fastq.gz"), emit: fastq_files, optional: true
    path "barcoding_summary.txt", emit: summary

    script:
    barcode_both_ends_flag = params.barcode_both_ends ? '--barcode-both-ends' : ''
    """
    dorado demux \
        --kit-name ${params.barcode_kit} \
        --output-dir demux_out/ \
        --emit-fastq \
        --emit-summary \
        ${barcode_both_ends_flag} \
        ${bam_file}

    # Dorado writes to demux_out/<barcode>/<basename>.fastq
    # Rename to <batch_id>_<barcode>.fastq (unique across batches)
    find demux_out -name '*.fastq' | while IFS= read -r fq; do
        bc=\$(basename \$(dirname "\$fq"))
        mv "\$fq" "${batch_id}_\${bc}.fastq"
    done

    # Compress FASTQ files for storage efficiency
    for fq in *.fastq; do
        [ -f "\$fq" ] && gzip "\$fq"
    done

    # Copy summary if present
    cp demux_out/barcoding_summary.txt . 2>/dev/null || \
        echo "No barcoding_summary.txt found" > barcoding_summary.txt

    # Check demux rates and warn if mostly unclassified
    python3 ${check_script} \
        --summary barcoding_summary.txt \
        --warn-threshold 0.9
    """
}
