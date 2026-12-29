// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  BandShade.cpp
	@brief A kernel filter for the tests. BandShadeKernel.slang declares its parameters.
*/
#include <ofxgrip/ofx/archetypes/KernelImageEffect.hpp>
#include <ofxgrip/ofx/effect/Registration.hpp>

using namespace ofxgrip;

OFXGRIP_DECLARE_KERNEL(BandShadeKernel);

namespace {

const KernelPrograms& bandShadePrograms()
{
	static const KernelPrograms programs({kernelRecordFor(OFXGRIP_KERNEL(BandShadeKernel))});
	return programs;
}

class BandShade final : public KernelImageEffect {
public:
	BandShade() : KernelImageEffect(bandShadePrograms()) {}

protected:
	void configure(EffectDescriptor& effect) override
	{
		effect.label = "Fixture band shade";
		effect.grouping = "Fixtures";
	}
};

void registerEffects()
{
	registerEffect<BandShade>({.identifier = "com.belisoful.fixture.bandshade"});
}

}  // namespace

OFXGRIP_BUNDLE(registerEffects)
