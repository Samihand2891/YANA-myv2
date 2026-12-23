# YANA-myv2

A SystemVerilog study of the YANA event-driven spiking neural network accelerator, with an emphasis on configurable feedforward and recurrent networks.

## Architecture

![Conceptual block diagram of the YANA single-core architecture](docs/yana-image.png)

This explanatory diagram was generated for this repository from the YANA paper and public RTL. It is not a figure reproduced from the paper. Refer to the paper for the original design description and technical details.

## Proposed change 1 — Match the reservoir dynamics

**Status — design proposal.** This extension has not been implemented or validated. The smoke-test results below describe the existing accelerator.

The goal is to support a current-based LIF reservoir with persistent decaying synaptic current and a refractory period. A past input can continue driving a neuron after new input events stop. The accelerator therefore needs to advance those dynamics during silent input intervals as well as when spikes arrive.

### Proposed architecture

![Proposed YANA reservoir mode with persistent current, refractory state, full population scanning and next-tick recurrent feedback](docs/yana_reservoir_architecture.png)

This generated diagram illustrates the proposed first implementation. It assumes a shared synaptic decay constant and a one-tick recurrent delay. The precise integration order, reset behavior and refractory rules must match the software reservoir reference.

### State and datapath

| Quantity | Role |
|---|---|
| Incoming sum J | Weighted contributions assigned to one biological tick; consumed once |
| Synaptic current I_syn | Persistent current that decays and receives new contributions |
| Membrane potential V | Persistent voltage state driven by current and membrane leak |
| Refractory expiry | Logical tick at which firing and membrane integration can resume under the selected model |

A shared neuron datapath reads the state, decays the synaptic current, adds the incoming sum, integrates the membrane, applies refractory and threshold rules, and writes back the updated state. The proposed refractory policy holds the membrane at reset while synaptic current continues evolving. Resetting the membrane after a spike does not automatically clear the current.

### Scheduling and recurrent feedback

A scan scheduler visits every configured reservoir neuron once per biological tick, including ticks with no external events. Completion requires all issued updates to finish writing back.

The proposed execution sequence is **collect arrivals → scan neurons → dispatch spikes → swap input-sum banks → advance one tick**. The current bank supplies contributions for tick k. Recurrent spikes generated during that tick pass through routing and weight lookup into the next bank for tick k+1. All pending writes must finish before the bank roles swap. Consumed entries are cleared before reuse. A tick spike buffer holds up to one spike per neuron until dispatch.

### Main RTL changes

| Module | Planned responsibility |
|---|---|
| New reservoir neuron datapath, based on `lif_neuron.sv` | Current decay, membrane integration, refractory handling and firing |
| `neuron_wrapper.sv` | Read and write membrane, current and refractory state using the same neuron ID |
| New scan scheduler, connected in `core.sv` | Issue each configured neuron once per tick and track completed updates |
| `core.sv` and `synapse.sv` | Integrate the current/next input-sum banks and handle consumption and queue bookkeeping |
| `control/control_unit.sv` | Advance every required biological tick and wait for scan, writeback and dispatch completion |

The first validation target is one neuron receiving a brief input burst and firing later from residual current. Subsequent checks cover refractory behavior, two-neuron feedback with the selected delay, and agreement of current, membrane and spike traces with the software model.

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


