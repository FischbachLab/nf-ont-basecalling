#!/usr/bin/env python3
"""
Check demultiplexing classification rates from a Dorado barcoding summary.

Dorado's barcoding_summary.txt is a tab-separated file with per-read
barcode assignments. This script computes the fraction of unclassified
reads and warns if it exceeds a threshold (common misconfiguration signal).

Usage:
    python3 check_demux_rates.py --summary <barcoding_summary.txt> --warn-threshold 0.9
"""

import argparse
import sys
from collections import Counter
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(
        description="Check demux classification rates"
    )
    parser.add_argument(
        "--summary",
        required=True,
        help="Path to Dorado barcoding_summary.txt",
    )
    parser.add_argument(
        "--warn-threshold",
        type=float,
        default=0.9,
        help="Warn if fraction of unclassified reads exceeds this (default: 0.9)",
    )
    args = parser.parse_args()

    summary_path = Path(args.summary)
    if not summary_path.exists():
        print(f"WARNING: Summary file not found: {args.summary}", file=sys.stderr)
        # Not fatal — summary may not always be present
        sys.exit(0)

    # Parse the summary. Dorado barcoding_summary.txt columns include:
    # filename, read_id, barcode, barcode_score, ...
    # The barcode column contains "barcodeNN" or "unclassified".
    barcode_counts = Counter()
    total = 0

    try:
        with open(summary_path) as f:
            header = f.readline().strip().split("\t")
            # Find the barcode column
            bc_idx = None
            for i, col in enumerate(header):
                if col.lower() in ("barcode", "barcode_name", "bc"):
                    bc_idx = i
                    break

            if bc_idx is None:
                print(
                    f"WARNING: Could not find barcode column in summary. "
                    f"Header: {header}",
                    file=sys.stderr,
                )
                sys.exit(0)

            for line in f:
                fields = line.strip().split("\t")
                if len(fields) > bc_idx:
                    bc = fields[bc_idx]
                    barcode_counts[bc] += 1
                    total += 1
    except Exception as e:
        print(f"WARNING: Error parsing summary file: {e}", file=sys.stderr)
        sys.exit(0)

    if total == 0:
        print("WARNING: No reads found in summary file", file=sys.stderr)
        sys.exit(0)

    # Report per-barcode counts
    print(f"\nDemultiplexing summary ({total} total reads):")
    print("-" * 50)
    for bc, count in barcode_counts.most_common():
        pct = 100.0 * count / total
        print(f"  {bc:20s}  {count:>10d}  ({pct:5.1f}%)")

    # Check unclassified rate
    unclassified = barcode_counts.get("unclassified", 0)
    unclassified_frac = unclassified / total

    print("-" * 50)
    print(f"Unclassified: {unclassified}/{total} ({unclassified_frac:.1%})")

    if unclassified_frac > args.warn_threshold:
        print(
            f"\nWARNING: {unclassified_frac:.1%} of reads are unclassified "
            f"(threshold: {args.warn_threshold:.0%}).",
            file=sys.stderr,
        )
        print(
            "Common causes:\n"
            "  1. Barcodes were trimmed during basecall (use --no-trim in basecall)\n"
            "  2. Wrong barcode kit name (check --barcode_kit matches your kit)\n"
            "  3. Poor barcode ligation or low input quality\n"
            "  4. Mid-strand barcode detection marking chimeric reads as unclassified",
            file=sys.stderr,
        )

    print("Demux rate check complete")


if __name__ == "__main__":
    main()
