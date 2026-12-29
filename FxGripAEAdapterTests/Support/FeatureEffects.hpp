// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FeatureEffects.hpp
	@brief One effect for each of AEGrip's features that keep something for an applied effect.
*/
#pragma once

#include <aegrip/ae/features/Analysis.hpp>
#include <aegrip/ae/features/EffectWindow.hpp>
#include <aegrip/ae/features/Inference.hpp>
#include <aegrip/ae/features/InstanceTracker.hpp>
#include <aegrip/ae/features/SimulationBake.hpp>
#include <aegrip/ae/features/Space.hpp>

#include <atomic>
#include <filesystem>
#include <functional>
#include <future>

namespace fixtures {

/*! The folder the effects write into. A test sets it before it makes an effect. */
extern std::filesystem::path folder;

/*! "Windowed": a button at 1. */
extern std::function<aegrip::Error(aegrip::ParamChange&, const aegrip::EffectWindow&)> onWindow;
/*! Runs for each new window, with the identifier of its effect. */
extern std::function<void(aegrip::InstanceWindow&, const std::string&)> onPrepare;
const aegrip::EffectWindow& windows();
/*! The applied effects of "Windowed" that AEGrip knows. */
std::vector<std::string> windowedEffects();

/*! "Analyzed": a button at 1. The render shows the record of its frame as gray, and black without one. */
extern aegrip::AnalysisRequest analysis;
extern aegrip::AnalysisResult analyzed;
extern int analysisEnds;

/*! "Modelled": the strength at 1, and a button at 2 that makes a clip. */
struct Model final : aegrip::InferenceBackend {
	std::atomic<bool> ready{true};
	std::atomic<int> runs{0};
	/*! A run waits here when it is valid. */
	std::shared_future<void> gate;
	bool isReady() const noexcept override { return ready; }
	std::string identifier() const override { return "tests"; }
	/*! Multiplies the image by the strength, or makes a clip where there is none. */
	aegrip::Error run(const aegrip::InferenceRequest& request, aegrip::InferenceResult& result) override;
};
extern std::shared_ptr<Model> model;
const aegrip::GeneratedClips& clips();

/*! "Baked": the pull at 1. A frame shows where its body is as gray. */
extern std::atomic<int> simulated;
const aegrip::PhysicsBake& bakes();

/*! "Staged": the scene's parameters from 100, with two lights. */
aegrip::SceneSnapshot lastScene();

}  // namespace fixtures
