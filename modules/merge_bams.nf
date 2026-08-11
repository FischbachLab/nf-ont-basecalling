/*
 * MERGE_BAMS
 * ==========
 * Merges per-batch BAM files into a single unsorted BAM for demux.
 * Uses samtools merge. If only one batch, passes through directly.
 *
 * Input:  path(bam_files) - list of BAM files from all basecall batches
 * Output: path("all_calls.bam")
 */

process MERGE_BAMS {

    tag "merge"
    label 'cpu'

    input:
    path bam_files

    output:
    path "all_calls.bam", emit: merged_bam

    script:
    n_bams = bam_files.size()
    if (n_bams == 1) {
        """
        cp ${bam_files[0]} all_calls.bam
        """
    } else {
        """
        samtools merge -f all_calls.bam ${bam_files}
        """
    }
}
