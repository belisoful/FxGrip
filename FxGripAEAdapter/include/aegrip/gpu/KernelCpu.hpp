// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  KernelCpu.hpp
	@brief The glue between a kernel's emitted C++ and the CPU backend: the entry adapter the
	       build generates, and the record a plug-in registers with its catalog.

	Introduced in AEGrip 0.1.0. `aegrip_add_kernels` (cmake/AEGripKernels.cmake) compiles each
	kernel's emitted C++ into the plug-in through a generated adapter that defines
	`aegrip_cpu_kernel_<name>` with the `CpuKernelEntry` signature, and embeds the kernel's
	sources and reflection JSON as byte arrays. `AEGRIP_KERNEL(name)` declares those symbols and
	yields the `KernelRecord` with every target the build emitted.
*/
#pragma once

#include <aegrip/core/KernelCatalog.hpp>

#include <cstddef>
#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! One embedded kernel, as the generated adapter describes it. */
struct EmbeddedKernel {
	const char* name;
	const char* entryPoint;
	const unsigned char* slangSource;
	std::size_t slangLength;
	const unsigned char* metalSource;
	std::size_t metalLength;
	const unsigned char* metalLayout;
	std::size_t metalLayoutLength;
	const unsigned char* cppLayout;
	std::size_t cppLayoutLength;
	void* cpuEntry;
	/*! The SPIR-V module and its reflection JSON, for the Vulkan backend. Introduced in AEGrip
	    0.1.0; the length is 0 when the kernel has no SPIR-V build. */
	const unsigned char* spirv;
	std::size_t spirvLength;
	const unsigned char* spirvLayout;
	std::size_t spirvLayoutLength;
	/*! The PTX module `nvcc` compiled from the emitted CUDA source, and the CUDA reflection
	    JSON, for the CUDA backend. Introduced in AEGrip 0.1.0; the length is 0 when the kernel
	    has no PTX build. */
	const unsigned char* cudaModule;
	std::size_t cudaModuleLength;
	const unsigned char* cudaLayout;
	std::size_t cudaLayoutLength;
	/*! The OpenCL C an author wrote beside the Slang source, for the OpenCL backend. Introduced in
	    AEGrip 0.1.0; the length is 0 when the kernel has none. */
	const unsigned char* openCLSource;
	std::size_t openCLLength;
};

/*! The catalog record of an embedded kernel: one universal implementation for each build the
    kernel embeds (Metal source, SPIR-V module, PTX module), a native one for its OpenCL C, and the
    CPU build when the entry exists. */
KernelRecord kernelRecordFor(const EmbeddedKernel& kernel);

AEGRIP_NAMESPACE_END

/*! Declares the generated adapter's record of a kernel. Place it at global scope, once per
    translation unit that names the kernel. */
#define AEGRIP_DECLARE_KERNEL(name) extern const ::aegrip::EmbeddedKernel aegrip_embedded_kernel_##name
/*! The `EmbeddedKernel` of a declared kernel. */
#define AEGRIP_KERNEL(name) (::aegrip_embedded_kernel_##name)
