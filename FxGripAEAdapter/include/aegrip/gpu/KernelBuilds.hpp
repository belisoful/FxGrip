// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  KernelBuilds.hpp
	@brief The parsed builds of one embedded kernel, one per API.

	Introduced in AEGrip 0.1.0. The library's own kernels (the colourspace conversion, the Space
	scene renderer, the pixel stage) hold their builds here.
*/
#pragma once

#include <aegrip/core/KernelCatalog.hpp>
#include <aegrip/core/KernelLayout.hpp>
#include <aegrip/core/KernelValues.hpp>
#include <aegrip/gpu/KernelCpu.hpp>

#include <map>

AEGRIP_NAMESPACE_BEGIN

/*! A kernel's build for one API. */
struct KernelBuild {
	const KernelImplementation* implementation{nullptr};
	KernelLayout layout;
	KernelBindingPlan plan;
};

/*! The object is not copied, because a build points into its catalog. */
class KernelBuilds {
public:
	explicit KernelBuilds(const EmbeddedKernel& kernel);
	KernelBuilds(const KernelBuilds&) = delete;
	KernelBuilds& operator=(const KernelBuilds&) = delete;

	const KernelRecord& record() const noexcept { return *record_; }
	/*! The build for an API, or null when the kernel embeds none for it or its layout does not
	    parse. `None` is the CPU build. */
	const KernelBuild* find(GpuApi api) const noexcept;

private:
	KernelCatalog catalog_;
	const KernelRecord* record_;
	std::map<GpuApi, KernelBuild> builds_;
};

AEGRIP_NAMESPACE_END
