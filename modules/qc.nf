/*
 * QC
 * ==
 * Generates NanoPlot QC report for a single barcode's FASTQ.
 *
 * Input:  tuple val(barcode), path(fastq)
 * Output: path("NanoPlot_${barcode}") - directory of NanoPlot report files
 */

process QC {

    tag "qc_${barcode}"
    label 'cpu'
    publishDir "${params.outdir}/qc", mode: 'copy'

    input:
    tuple val(barcode), path(fastq)

    output:
    path "NanoPlot_${barcode}", emit: nanoplot_reports

    script:
    """
    NanoPlot \
        --fastq ${fastq} \
        --outdir NanoPlot_${barcode} \
        --N50 \
        --loglength
    """
}

/*
 * OVERALL_QC
 * ==========
 * Generates NanoPlot QC report on all reads combined.
 *
 * Input:  path(all_fastq) - list of all FASTQ.gz files
 * Output: path("NanoPlot_overall")
 */

process OVERALL_QC {

    tag "overall_qc"
    label 'cpu'
    publishDir "${params.outdir}/qc", mode: 'copy'

    input:
    path all_fastq

    output:
    path "NanoPlot_overall", emit: overall_report

    script:
    """
    # Concatenate all FASTQ.gz into one for overall QC
    zcat ${all_fastq} > all_reads.fastq

    NanoPlot \
        --fastq all_reads.fastq \
        --outdir NanoPlot_overall \
        --N50 \
        --loglength
    """
}

/*
 * MULTIQC
 * =======
 * Aggregates NanoPlot reports across all barcodes into a single report.
 *
 * Input:  path(qc_dirs) - list of NanoPlot_* directories
 * Output: path("multiqc_report.html")
 */

process MULTIQC {

    tag "multiqc"
    label 'cpu_small'
    publishDir "${params.outdir}/multiqc", mode: 'copy'

    input:
    path qc_dirs

    output:
    path "multiqc_report.html", emit: report

    script:
    """
    multiqc ${qc_dirs} -o . -n multiqc_report
    """
}
