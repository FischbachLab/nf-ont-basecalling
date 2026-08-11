#!/usr/bin/env python3
"""
Detect whether FAST5 files in a directory are single-read or multi-read format.

Single-read FAST5: one read per file (common in pre-2018 MinKNOW data).
Multi-read FAST5:  multiple reads per file (default in later MinKNOW versions).

Usage:
    python3 detect_single_read_fast5.py --input <dir_or_files> --output <result_file>

Writes "single" or "multi" to the output file.
"""

import argparse
import sys
from pathlib import Path

import h5py


def count_reads_in_fast5(filepath):
    """Count the number of reads in a FAST5 file."""
    try:
        with h5py.File(filepath, "r") as f:
            # Multi-read FAST5: reads are under /read_<uuid> groups at root
            # Single-read FAST5: one read under /read_<uuid>
            read_groups = [
                k for k in f.keys() if k.startswith("read_")
            ]
            return len(read_groups)
    except Exception as e:
        print(f"WARNING: Could not read {filepath}: {e}", file=sys.stderr)
        return 0


def main():
    parser = argparse.ArgumentParser(
        description="Detect single-read vs multi-read FAST5 format"
    )
    parser.add_argument(
        "--input",
        required=True,
        help="Directory or glob of FAST5 files to check",
    )
    parser.add_argument(
        "--output",
        required=True,
        help="Output file to write result ('single' or 'multi')",
    )
    parser.add_argument(
        "--sample-size",
        type=int,
        default=5,
        help="Number of files to sample (default: 5)",
    )
    args = parser.parse_args()

    # Collect FAST5 files
    input_path = Path(args.input)
    if input_path.is_dir():
        fast5_files = sorted(input_path.glob("*.fast5"))
    else:
        # Treat as glob pattern or file list
        fast5_files = sorted(Path(".").glob(args.input))

    if not fast5_files:
        print(f"ERROR: No FAST5 files found in {args.input}", file=sys.stderr)
        sys.exit(1)

    # Sample a subset of files
    sample = fast5_files[: args.sample_size]
    read_counts = [count_reads_in_fast5(f) for f in sample]

    valid_counts = [c for c in read_counts if c > 0]
    if not valid_counts:
        print(
            f"ERROR: Could not read any valid FAST5 files from {args.input}",
            file=sys.stderr,
        )
        sys.exit(1)

    # If all sampled files have exactly 1 read, treat as single-read
    is_single = all(c == 1 for c in valid_counts)

    result = "single" if is_single else "multi"
    print(f"Sampled {len(sample)} files, read counts: {read_counts}")
    print(f"Detected format: {result}")

    with open(args.output, "w") as f:
        f.write(result + "\n")


if __name__ == "__main__":
    main()
