## FalconFloat

**Paper**: FalconFloat: An Open-Source, Specialized Floating-Point Unit for FALCON Signature Generation on FPGA

**Conference**: Proceedings of the 2026 International Conference on Field Programmable Technology (ICFPT), December 7-10, 2026, Honolulu, Hawaii, USA.

## Using the units

Each unit in `rtl/` is a standalone module with its own testbench, and they are meant to be picked individually and connected for your own FALCON schedule. `fpr_top` wraps them together for convenience and testing, but it is not tuned for any particular FALCON implementation. See [HOW_TO_USE_README.md](HOW_TO_USE_README.md) for the tools, the testbenches and the module parameters.

## Citation

_The DOI is from the proceedings, but it is not yet showing up on doi.org_

**DOI**: ```10.1109/ICFPT69543.2026.00040```

**BibTeX**:

```bibtex
To be added soon.
```

## Contact

Sharath Pendyala

spendya@ncsu.edu

sharathpawan@gmail.com

## Acknowledgements

This paper is supported in part by the National Science Foundation (NSF) Award No. 2350142 and Deutsche Forschungsgemeinschaft (DFG) Award No. 543352068.

## Planned updates

We plan to add a few configurations of exponential IPs targeting FALCON. Expected: December 2026 - January 2027.
