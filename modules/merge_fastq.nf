/*
 * MERGE_FASTQ
 * ===========
 * Merges per-batch per-barcode FASTQ files into one file per barcode.
 *
 * Gzip files can be concatenated directly with cat — the result is a
 * valid gzip stream. No decompression/recompression needed.
 *
 * Input:  tuple val(barcode), path(fastq_files) - one tuple per barcode,
 *         fastq_files is a list of per-batch FASTQ.gz files for that barcode
 * Output: tuple val(barcode), path("${barcode}.fastq.gz")
 */

process MERGE_FASTQ {

    tag "merge_${barcode}"
    label 'cpu_small'
    publishDir "${params.outdir}/demux", mode: 'copy'

    input:
    tuple val(barcode), path(fastq_files)

    output:
    tuple val(barcode), path("${barcode}.fastq.gz"), emit: merged_fastq

    script:
    n_files = fastq_files.size()
    if (n_files == 1) {
        """
        cp ${fastq_files[0]} ${barcode}.fastq.gz
        """
    } else {
        """
        cat ${fastq_files} > ${barcode}.fastq.gz
        """
    }
}
