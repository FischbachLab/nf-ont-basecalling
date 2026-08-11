/*
 * FAST5_TO_POD5
 * =============
 * Converts a batch of FAST5 files to a single POD5 file.
 * Handles both single-read and multi-read FAST5 formats.
 *
 * Input:  path(fast5_files) - a list of FAST5 files (one batch)
 *         path(detect_script), path(validate_script) - helper scripts
 * Output: tuple val(batch_id), path("batch_N.pod5")
 */

process FAST5_TO_POD5 {

    tag "batch_${task.index}"
    label 'cpu'
    publishDir "${params.outdir}/pod5", mode: 'copy', enabled: params.save_pod5

    input:
    path fast5_files
    path detect_script
    path validate_script

    output:
    tuple val("batch_${task.index}"), path("batch_${task.index}.pod5"), emit: pod5

    script:
    """
    # Detect single-read vs multi-read FAST5
    python3 ${detect_script} \
        --input . \
        --output detection_result.txt

    is_single=\$(cat detection_result.txt)

    if [ "\$is_single" = "single" ]; then
        echo "Detected single-read FAST5; merging to multi-read first..."
        single_to_multi_fast5 \
            --batch_size 4000 \
            --input_path . \
            --save_path multi_fast5/ \
            --filename_base batch \
            --flowcell "${params.flowcell}" \
            --kit "${params.kit}"
        fast5_input="multi_fast5/*.fast5"
    else
        echo "Detected multi-read FAST5; converting directly."
        fast5_input="*.fast5"
    fi

    # Convert FAST5 -> POD5
    pod5 convert fast5 \$fast5_input \
        --output batch_${task.index}.pod5 \
        --threads ${task.cpus} \
        --force-overwrite

    # Validate: ensure POD5 has reads
    python3 ${validate_script} \
        --input batch_${task.index}.pod5 \
        --min-reads 1
    """
}
