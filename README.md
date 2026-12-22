# YANA-myv2

A SystemVerilog study of the YANA event-driven spiking neural network accelerator, with an emphasis on configurable feedforward and recurrent networks.

## Architecture

![Conceptual block diagram of the YANA single-core architecture](docs/yana-image.png)

This explanatory diagram was generated for this repository from the YANA paper and public RTL. It is not a figure reproduced from the paper. Refer to the paper for the original design description and technical details.

## Paper

Brian Pachideh, Sven Nitzsche, Moritz Neher, Jann Krausse, Carmen Weigelt, Klaus Knobloch, Victor Pazmino Betancourt, and Juergen Becker, “YANA: Bridging the Neuromorphic Simulation-to-Hardware Gap,” *Brain Informatics*, 2025. [arXiv:2604.03432](https://arxiv.org/abs/2604.03432).

## License

No license has been selected for this repository yet. All rights are reserved by default. Please contact the repository owner before reusing or distributing its contents.

The diagram above is an original generated illustration. The paper and cited third-party materials remain under their respective rights and terms.

## Verified accelerator smoke test

A supplied SHD sample was replayed through the compiled upstream accelerator testbench on 22 December 2026. All 20 output neuron states matched the golden reference at timestep 101. The predicted class and target were both 5.

| Item | Observed result |
|---|---|
| Dataset and sample | `shd_0`, sample 0 |
| Samples completed | 1 |
| Input events | 5,688 |
| Sample processing cycles | 124,551 |
| Simulated sample latency | 1.2455 ms at the testbench's 100 MHz clock |
| Initialization cycles | 168,868, reported separately |
| Loaded weights | 852 |
| Output-state comparison | 20 of 20 matched at timestep 101 |
| Classification | Target 5, prediction 5 |
| Simulator | Verilator 5.049 devel, revision v5.048-279-ga534a1d1b (mod) |
| C++ compiler | GCC 11.4.0 |

This establishes basic execution and final output-state agreement for one supplied sample. It does not establish full-dataset accuracy, intermediate spike agreement, FPGA timing closure or measured hardware performance. The existing simulator binary was reused for this capture; its build revision was not independently established.

[Full captured simulation log](results/shd_0-sample0.log)

### Reproduce in the YANA container

From the repository root mounted into a Linux container:

```bash
cd /workspace/hardware_accelerator/sim/tb_yana_top
make run-fast DATASETS=shd_0 NUM_SAMPLES=1 JOBS=2
```

For this capture, the already compiled executable was run directly from the same directory:

```bash
./obj_dir_fast/Vtb_yana_top +datasets=shd_0 +num_samples=1
```

The existing `waveform.fst` came from an earlier user run and is not the waveform of this captured replay. Waveforms and generated simulator files remain local.

