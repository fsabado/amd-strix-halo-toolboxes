# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This project provides pre-built container toolboxes for running LLMs on **AMD Ryzen AI Max "Strix Halo"** integrated GPUs using [llama.cpp](https://github.com/ggerganov/llama.cpp). The containers use Fedora's Toolbx system and support multiple GPU backends: Vulkan (RADV, AMDVLK) and ROCm/HIP.

The toolboxes are automatically rebuilt whenever the llama.cpp master branch updates, ensuring users have the latest bug fixes and model support.

## Architecture

### Multi-stage Container Builds

All containers use a two-stage build pattern:
- **Builder stage**: Fedora Rawhide base with full build toolchain, compiles llama.cpp from source
- **Runtime stage**: Minimal Fedora Rawhide with only runtime dependencies, copies compiled binaries from builder

### GPU Target Specification

All builds target **gfx1151** (AMD Strix Halo architecture). This is hardcoded in CMake flags:
- Vulkan builds: No specific GPU target needed (runtime selection)
- ROCm builds: `-DAMDGPU_TARGETS=gfx1151`

### Backend-Specific Configuration

**Vulkan toolboxes** (Dockerfile.vulkan-radv, Dockerfile.vulkan-amdvlk):
- Compile with `-DGGML_VULKAN=ON`
- Require `/dev/dri` device access only
- Use Mesa RADV (open) or AMD AMDVLK (official) drivers
- Binaries installed to `/usr/sbin/`

**ROCm toolboxes** (Dockerfile.rocm-*):
- Compile with `-DGGML_HIP=ON -DLLAMA_HIP_UMA=ON`
- Require both `/dev/dri` and `/dev/kfd` device access
- Set `ROCBLAS_USE_HIPBLASLT=1` by default in runtime profile
- Binaries installed to `/usr/local/bin/`
- ROCm packages from https://repo.radeon.com/rocm/

**ROCWMMA variants** (Dockerfile.rocm-*-rocwmma):
- Build and install rocWMMA from source using `build-rocwmma.sh`
- Apply patches via `apply-rocwmma-fix.sh`
- Add `-DGGML_HIP_ROCWMMA_FATTN=ON` to enable flash attention optimization
- Requires explicit OpenMP configuration for ROCm toolchains

## Common Commands

### Creating Toolboxes

Create a Vulkan RADV toolbox:
```bash
toolbox create llama-vulkan-radv \
  --image docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv \
  -- --device /dev/dri --group-add video --security-opt seccomp=unconfined
```

Create a ROCm 6.4.4 ROCWMMA toolbox:
```bash
toolbox create llama-rocm-6.4.4-rocwmma \
  --image docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-6.4.4-rocwmma \
  -- --device /dev/dri --device /dev/kfd \
  --group-add video --group-add render --group-add sudo --security-opt seccomp=unconfined
```

### Refreshing Toolboxes

Update all toolboxes with latest images:
```bash
./refresh-toolboxes.sh all
```

Update specific toolboxes:
```bash
./refresh-toolboxes.sh llama-vulkan-radv llama-rocm-6.4.4-rocwmma
```

### Building Containers Locally

Build a specific backend from source:
```bash
cd toolboxes
podman build --no-cache -t llama-vulkan-radv -f Dockerfile.vulkan-radv .
podman build --no-cache -t llama-rocm-6.4.4-rocwmma -f Dockerfile.rocm-6.4.4-rocwmma .
```

### Running Benchmarks

Execute full benchmark suite across all toolboxes:
```bash
cd benchmark
./run_benchmarks.sh
```

The script:
- Finds all `.gguf` models in `benchmark/models/` (single-file or first shard only)
- Runs `llama-bench` in each toolbox with various configurations
- For ROCm: Tests both default (HIPBLASLT=1) and HIPBLASLT=0 variants
- For all: Tests baseline and flash attention (-fa 1) modes
- Saves logs to `benchmark/results/`
- Skips existing results automatically

Generate JSON results from logs:
```bash
cd benchmark
./generate_results.json.py
```

### Using Llama.cpp Inside Toolboxes

Enter a toolbox:
```bash
toolbox enter llama-vulkan-radv
```

List available GPU devices:
```bash
llama-cli --list-devices
```

Run inference with all layers on GPU and flash attention:
```bash
llama-cli --no-mmap -ngl 999 -fa -m /path/to/model.gguf
```

Estimate VRAM requirements:
```bash
gguf-vram-estimator.py /path/to/model.gguf --contexts 4096 32768
```

## Directory Structure

- `toolboxes/` - Dockerfiles and build scripts for each backend variant
- `benchmark/` - Benchmark runner and results
  - `run_benchmarks.sh` - Main benchmark orchestration script
  - `generate_results.json.py` - Parses log files into structured JSON
  - `results/` - Raw benchmark log files
- `docs/` - Extended documentation (benchmarks.md, building.md, vram-estimator.md, index.html)
- `.github/workflows/` - CI/CD automation
  - `poll-llama-cpp.yaml` - Checks llama.cpp for updates every 4 hours
  - `build_and_publish.yml` - Builds and publishes containers to Docker Hub
  - `prune-old-toolboxes.yml` - Cleanup workflow
- `refresh-toolboxes.sh` - Helper script to update local toolboxes

## CI/CD Automation

The repository uses GitHub Actions for automated builds:

1. **poll-llama-cpp.yaml** runs every 4 hours:
   - Fetches latest commit SHA from llama.cpp repo
   - Compares with stored artifact from previous run
   - If changed, triggers build_and_publish.yml workflow
   - Saves new SHA as artifact

2. **build_and_publish.yml** builds all backends:
   - Can be triggered manually or by polling workflow
   - Builds containers in parallel using matrix strategy
   - Publishes to Docker Hub with two tags:
     - Immutable: `${backend}_${timestamp}` (e.g., `vulkan-radv_20250928T143022`)
     - Channel: `${backend}` (e.g., `vulkan-radv`)
   - Frees up runner disk space before builds

To manually trigger builds:
- Go to Actions → "Build & Publish AMD Strix Halo Toolboxes"
- Run workflow with specific backends or "all"

## Key Implementation Details

### ROCm Build Considerations

ROCm builds require careful environment setup:
- Set ROCM_PATH, HIP_PATH, HIP_CLANG_PATH, HIP_DEVICE_LIB_PATH
- Exclude unnecessary packages (*sdk*, *samples*, *-doc*) to reduce image size
- rocWMMA builds need OpenMP explicitly configured (handled in build-rocwmma.sh)
- Patch mma.cuh to define HIP_HAS_SHFL_SYNC_FUNCS for compatibility

### VRAM Estimation

The `gguf-vram-estimator.py` tool calculates total memory requirements:
- Model weight size (from GGUF metadata)
- Context memory (varies with context length and model architecture)
- Fixed overhead (~2 GiB)

Example usage is documented in docs/vram-estimator.md.

### Benchmark Result Format

Benchmark logs are plain text output from llama-bench. The generate_results.json.py script parses these into structured JSON with fields:
- model_name, backend, hipblaslt_enabled, flash_attention_enabled
- pp512 (prompt processing at 512 tokens)
- tg128 (token generation at 128 tokens)

The docs/index.html provides an interactive viewer for benchmark results.

## Supported Backends (Current)

| Backend Tag | Description |
|-------------|-------------|
| `vulkan-amdvlk` | Vulkan with AMD official driver (fastest PP, 2GB allocation limit) |
| `vulkan-radv` | Vulkan with Mesa RADV (most stable, best TG performance) |
| `rocm-6.4.4` | ROCm 6.4.4 with hipBLASLt |
| `rocm-6.4.4-rocwmma` | ROCm 6.4.4 with ROCWMMA flash attention |
| `rocm-7rc` | ROCm 7.0 Release Candidate |
| `rocm-7rc-rocwmma` | ROCm 7.0 RC with ROCWMMA |

Note: Retired backends (rocm-6.4.2, rocm-6.4.3, rocm-7beta) still have Dockerfiles but are not actively built.

## Development Workflow

When modifying toolbox builds:
1. Edit the appropriate Dockerfile.${backend} in toolboxes/
2. Test build locally: `podman build --no-cache -t test-${backend} -f Dockerfile.${backend} .`
3. Create test toolbox with proper device flags
4. Verify llama.cpp functionality: `toolbox enter test-${backend}` → `llama-cli --list-devices`
5. Commit changes
6. Push to trigger CI/CD (or manually trigger workflow for specific backend)

When adding new backends:
1. Create new Dockerfile.${backend-name} in toolboxes/
2. Add entry to refresh-toolboxes.sh TOOLBOXES array
3. Add to matrix in .github/workflows/build_and_publish.yml
4. Update README.md table of supported containers
5. Add to benchmark/run_benchmarks.sh CMDS array if running benchmarks

## Testing

There is no automated test suite. Manual testing workflow:
1. Build/pull toolbox image
2. Create toolbox with correct device flags
3. Enter toolbox and verify GPU access:
   - Vulkan: `vulkaninfo` should list GPU
   - ROCm: `rocminfo` should show gfx1151 device
4. Run llama-cli with a small model to verify inference works
5. For benchmarks, run benchmark suite and check logs for failures
