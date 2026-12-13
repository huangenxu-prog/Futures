#!/usr/bin/env python3
"""Compatibility entry point for existing workflows; use check-chart-engines.py."""
import runpy
from pathlib import Path

runpy.run_path(str(Path(__file__).with_name("check-chart-engines.py")), run_name="__main__")
