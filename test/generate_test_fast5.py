#!/usr/bin/env python3
"""
Generate synthetic multi-read FAST5 files for pipeline testing.

Creates minimal valid FAST5 files with random raw signal data so the
pipeline can be tested end-to-end without real ONT data. The signal
is random noise (not real DNA signal), so basecalling will produce
low-quality reads — this is expected for a structural test.

The FAST5 structure follows the multi-read format that pod5 convert expects:
  /read_<uuid>/Raw/Signal          (int16 dataset)
  /read_<uuid>/channel_id          (group with calibration attrs)
  /read_<uuid>/tracking_id         (group with run metadata)
  /read_<uuid>/context_tags        (group with kit/flowcell metadata)

Requires: h5py

Usage:
    python3 generate_test_fast5.py --output ./fast5 --num-reads 20
"""

import argparse
import random
import uuid
from pathlib import Path

import h5py
import numpy as np


def random_uuid():
    return str(uuid.uuid4())


def create_multi_read_fast5(filepath, num_reads, read_id_start=0):
    """Create a multi-read FAST5 file with the given number of reads."""
    run_id = random_uuid()

    with h5py.File(filepath, "w") as f:
        for i in range(num_reads):
            read_id = random_uuid()
            read_group_name = f"read_{read_id}"

            # Create read group
            rg = f.create_group(read_group_name)

            # Raw signal: random noise, 1000-5000 samples
            signal_length = random.randint(1000, 5000)
            raw_signal = np.random.randint(
                0, 4096, size=signal_length, dtype=np.int16
            )

            # Raw subgroup — read-level attributes go on the Raw GROUP,
            # not on the Signal dataset (this is what pod5 convert expects).
            raw = rg.create_group("Raw")
            raw.attrs["start_time"] = 0
            raw.attrs["start_address"] = 0
            raw.attrs["length"] = signal_length
            raw.attrs["sample_id"] = read_id_start + i
            raw.attrs["read_id"] = read_id
            raw.attrs["read_number"] = read_id_start + i
            raw.attrs["start_mux"] = 1
            raw.attrs["median_before"] = 0.0
            raw.attrs["num_minknow_events"] = 1
            raw.attrs["tracked_scaling_shift"] = 1.0
            raw.attrs["tracked_scaling_scale"] = 1.0
            raw.attrs["predicted_scaling_shift"] = 1.0
            raw.attrs["predicted_scaling_scale"] = 1.0
            raw.attrs["num_reads_since_mux_change"] = 0
            raw.attrs["time_since_mux_change"] = 0.0
            raw.attrs["end_reason"] = 0

            # Signal dataset (just the data, no attrs needed by pod5)
            raw.create_dataset("Signal", data=raw_signal, dtype="int16")

            # Channel info (inside read group, as pod5 expects)
            channel = rg.create_group("channel_id")
            channel.attrs["channel_number"] = 1
            channel.attrs["sampling_rate"] = 4000.0
            channel.attrs["digitisation"] = 8192.0
            channel.attrs["range"] = 8192.0
            channel.attrs["offset"] = 0.0

            # Tracking ID (inside read group, as pod5 expects)
            tracking = rg.create_group("tracking_id")
            tracking.attrs["flow_cell_id"] = "FAH00000"
            tracking.attrs["flow_cell_product_code"] = "FLO-MIN114"
            tracking.attrs["kit"] = "SQK-LSK114"
            tracking.attrs["experiment_type"] = "genomic_dna"
            tracking.attrs["sample_frequency"] = "4000"
            tracking.attrs["run_id"] = run_id
            tracking.attrs["device_id"] = "MN00000"

            # Context tags (inside read group, as pod5 expects)
            context = rg.create_group("context_tags")
            context.attrs["sequencing_kit"] = "sqk-lsk114"
            context.attrs["flowcell_type"] = "flow-cell-r10.4.1"

            # Read-specific attrs
            rg.attrs["read_id"] = read_id
            rg.attrs["read_number"] = read_id_start + i
            rg.attrs["start_time"] = 0
            rg.attrs["start_mux"] = 1
            rg.attrs["read_group_id"] = random_uuid()
            rg.attrs["pore_type"] = "not_set"


def main():
    parser = argparse.ArgumentParser(
        description="Generate synthetic FAST5 files for testing"
    )
    parser.add_argument(
        "--output",
        required=True,
        help="Output directory for FAST5 files",
    )
    parser.add_argument(
        "--num-reads",
        type=int,
        default=20,
        help="Total number of reads to generate (default: 20)",
    )
    parser.add_argument(
        "--reads-per-file",
        type=int,
        default=5,
        help="Reads per multi-read FAST5 file (default: 5)",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Random seed (default: 42)",
    )
    args = parser.parse_args()

    random.seed(args.seed)
    np.random.seed(args.seed)

    output_dir = Path(args.output)
    output_dir.mkdir(parents=True, exist_ok=True)

    num_files = (args.num_reads + args.reads_per_file - 1) // args.reads_per_file
    read_id_start = 0

    for file_idx in range(num_files):
        reads_this_file = min(args.reads_per_file, args.num_reads - read_id_start)
        if reads_this_file <= 0:
            break

        filename = output_dir / f"test_{file_idx:04d}.fast5"
        create_multi_read_fast5(filename, reads_this_file, read_id_start)
        print(f"Created {filename} ({reads_this_file} reads)")
        read_id_start += reads_this_file

    print(f"\nGenerated {read_id_start} reads in {num_files} FAST5 files at {output_dir}")


if __name__ == "__main__":
    main()
