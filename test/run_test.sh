#!/usr/bin/env bash
# ===========================================================================
# Test script for ONT FAST5 Basecalling Pipeline
# ===========================================================================
# Runs the pipeline on a small synthetic FAST5 dataset using the local
# (CPU) profile. Validates end-to-end functionality.
#
# Prerequisites:
#   - Nextflow installed
#   - Docker installed (for containers) OR tools installed natively:
#       pod5, ont_fast5_api, nanoplot, samtools, multiqc, dorado
#   - Python 3 with h5py
#
# Usage:
#   ./test/run_test.sh
# ===========================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PIPELINE_DIR="$(dirname "$SCRIPT_DIR")"
TEST_DATA_DIR="${SCRIPT_DIR}/data"
TEST_OUTPUT_DIR="${SCRIPT_DIR}/output"

echo "============================================"
echo "ONT FAST5 Basecalling Pipeline - Test Run"
echo "============================================"
echo "Pipeline dir : ${PIPELINE_DIR}"
echo "Test data    : ${TEST_DATA_DIR}"
echo "Test output  : ${TEST_OUTPUT_DIR}"
echo ""

# --- Check prerequisites ---
echo "Checking prerequisites..."

command -v nextflow >/dev/null 2>&1 || { echo "ERROR: nextflow not found"; exit 1; }
echo "  nextflow: $(nextflow -version 2>&1 | head -1)"

# --- Generate synthetic test data if not present ---
if [ ! -d "${TEST_DATA_DIR}/fast5" ] || [ -z "$(ls -A "${TEST_DATA_DIR}/fast5" 2>/dev/null)" ]; then
    echo ""
    echo "No test FAST5 data found. Generating synthetic data..."
    python3 "${SCRIPT_DIR}/generate_test_fast5.py" --output "${TEST_DATA_DIR}/fast5" --num-reads 20
fi

FAST5_COUNT=$(find "${TEST_DATA_DIR}/fast5" -name '*.fast5' | wc -l)
echo "  FAST5 files: ${FAST5_COUNT}"

if [ "${FAST5_COUNT}" -eq 0 ]; then
    echo "ERROR: No FAST5 files found in ${TEST_DATA_DIR}/fast5"
    exit 1
fi

# --- Run the pipeline ---
echo ""
echo "Running pipeline (local/CPU profile)..."
echo ""

rm -rf "${TEST_OUTPUT_DIR}"
mkdir -p "${TEST_OUTPUT_DIR}"

nextflow run "${PIPELINE_DIR}/main.nf" \
    --fast5_dir "${TEST_DATA_DIR}/fast5" \
    --outdir "${TEST_OUTPUT_DIR}" \
    --batch_size 10 \
    -profile test \
    -work-dir "${TEST_OUTPUT_DIR}/work"

# --- Verify outputs ---
echo ""
echo "============================================"
echo "Verifying outputs..."
echo "============================================"

PASS=true

check_file() {
    if [ -f "$1" ]; then
        echo "  PASS: $1 exists ($(du -h "$1" | cut -f1))"
    else
        echo "  FAIL: $1 missing"
        PASS=false
    fi
}

check_dir() {
    if [ -d "$1" ] && [ -n "$(ls -A "$1" 2>/dev/null)" ]; then
        echo "  PASS: $1/ exists and is non-empty"
    else
        echo "  FAIL: $1/ missing or empty"
        PASS=false
    fi
}

# Check demux outputs
check_dir "${TEST_OUTPUT_DIR}/demux"
check_file "${TEST_OUTPUT_DIR}/demux/barcoding_summary.txt"

# Check QC outputs (if run_qc is true)
check_dir "${TEST_OUTPUT_DIR}/qc"

echo ""
if [ "${PASS}" = true ]; then
    echo "============================================"
    echo "ALL CHECKS PASSED"
    echo "============================================"
    exit 0
else
    echo "============================================"
    echo "SOME CHECKS FAILED"
    echo "============================================"
    exit 1
fi
