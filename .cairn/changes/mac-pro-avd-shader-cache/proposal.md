## Why

Short repeat previews spend a material part of their startup time translating libplacebo shaders and preparing Vulkan pipelines. The current transient media users do not retain those caches by default.

## What changes

Add explicit shader caching to the Mac Pro AVD launcher. Cache-enabled jobs retain Mesa and libplacebo entries in private per-decoder directories. Leave the ordinary launcher, decoder isolation, output presets and system GPU settings unchanged.
