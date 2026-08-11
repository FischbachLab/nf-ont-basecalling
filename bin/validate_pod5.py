#!/usr/bin/env python3
"""
Validate a POD5 file by checking it contains at least a minimum number of reads.

Usage:
    python3 validate_pod5.py --input <file.pod5> --min-reads 1

Exits 0 if valid, 1 if invalid.
"""

import argparse
import sys


def main():
    parser = argparse.ArgumentParser(
        description="Validate POD5 file has minimum read count"
    )
    parser.add_argument("--input", required=True, help="POD5 file to validate")
    parser.add_argument(
        "--min-reads",
        type=int,
        default=1,
        help="Minimum number of reads required (default: 1)",
    )
    args = parser.parse_args()

    try:
        import pod5
    except ImportError:
        print("ERROR: pod5 package not installed", file=sys.stderr)
        sys.exit(1)

    try:
        with pod5.Reader(args.input) as reader:
            read_count = sum(1 for _ in reader.reads())
    except Exception as e:
        print(f"ERROR: Could not read POD5 file {args.input}: {e}", file=sys.stderr)
        sys.exit(1)

    print(f"POD5 file {args.input} contains {read_count} reads")

    if read_count < args.min_reads:
        print(
            f"ERROR: Read count {read_count} is below minimum {args.min_reads}",
            file=sys.stderr,
        )
        sys.exit(1)

    print("Validation passed")


if __name__ == "__main__":
    main()
