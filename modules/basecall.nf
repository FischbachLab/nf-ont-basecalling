/*
 * BASECALL
 * ========
 * Basecalls a POD5 file with Dorado using the configured model complex.
 * Outputs untrimmed BAM (barcodes preserved for downstream demux).
 *
 * Dorado v0.9.x model syntax:
 *   - Simple: "hac", "fast", "sup" (auto-detects chemistry from POD5 metadata)
 *   - Modified bases: "hac,5mCG_5hmCG" (comma-separated, appended to model)
 *
 * CRITICAL: --no-trim is mandatory. Trimming barcodes during basecall
 * and then re-classifying during demux is the #1 cause of
 * "all reads unclassified" errors.
 *
  echo "=== NVIDIA SMI ===" && nvidia-smi 2>&1 || true
        echo "=== CUDA_VISIBLE_DEVICES ===" && echo "CUDA_VISIBLE_DEVICES=\${CUDA_VISIBLE_DEVICES:-UNSET}"
        echo "=== NVIDIA env vars ===" && env | grep -i nvidia || true
        echo "=== /dev/nvidia devices ===" && ls -la /dev/nvidia* 2>&1 || true
        echo "=== LD_LIBRARY_PATH ===" && echo "\${LD_LIBRARY_PATH}"
        echo "=== Find libcuda.so ===" && find / -name "libcuda.so*" -type f 2>/dev/null || echo "libcuda.so NOT FOUND"
        echo "=== Find libnvidia-ml.so ===" && find / -name "libnvidia-ml.so*" -type f 2>/dev/null || echo "libnvidia-ml.so NOT FOUND"
        echo "=== ldconfig -p | grep cuda ===" && ldconfig -p 2>/dev/null | grep -i cuda || true
        echo "=== /usr/lib/x86_64-linux-gnu/libnvidia* ===" && ls -la /usr/lib/x86_64-linux-gnu/libnvidia* 2>&1 || true
 * Input:  tuple val(batch_id), path(pod5_file)
 * Output: tuple val(batch_id), path("${batch_id}.bam")
 */

process BASECALL {

    tag "batch_${batch_id}"
    label 'gpu'   // overridden to 'cpu' in cpu profile via config
    publishDir "${params.outdir}/bam", mode: 'copy', enabled: params.save_bam

    input:
    tuple val(batch_id), path(pod5_file)

    output:
    tuple val(batch_id), path("${batch_id}.bam"), emit: bam

    script:
    // Build model complex: append modified bases if specified
    // e.g. "hac" or "hac,5mCG_5hmCG"
    model_complex = params.modified_bases ? "${params.model},${params.modified_bases}" : params.model

    // Device selection: GPU profile uses cuda:all, CPU profile uses cpu
    if (params.device == 'cpu') {
        """
        dorado basecaller ${model_complex} ${pod5_file} \
            --no-trim \
            --device cpu \
            > ${batch_id}.bam
        """
    } else {
        """
        echo "=== Starting Dorado GPU ==="

        dorado basecaller ${model_complex} ${pod5_file} \
            --no-trim \
            --device cuda:all \
            > ${batch_id}.bam
        """
    }
}
