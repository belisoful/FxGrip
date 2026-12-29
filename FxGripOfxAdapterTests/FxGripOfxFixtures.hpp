// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripOfxFixtures.hpp
	@brief Effects whose hooks a test sets, for the parts of the adapter the examples do not reach.
*/
#pragma once

#include <ofxgrip/ofx/effect/ImageEffect.hpp>
#include <ofxgrip/ofx/features/Analysis.hpp>
#include <ofxgrip/ofx/features/EffectWindow.hpp>
#include <ofxgrip/ofx/features/Licensing.hpp>
#include <ofxgrip/ofx/features/PhysicsBake.hpp>
#include <ofxgrip/ofx/features/Versioning.hpp>

#include <functional>
#include <mutex>
#include <optional>
#include <string>

namespace fixtures {

/*! What a test does in an effect's hooks. */
struct Hooks {
	std::function<void(ofxgrip::ImageEffect& effect)> created;
	std::function<void(ofxgrip::ImageEffect& effect, const ofxgrip::InstanceChangedArgs& change)> changed;
	std::function<ofxgrip::Error(ofxgrip::ImageEffect& effect, ofxgrip::RenderFrame& frame)> render;
};
/*! The hooks of the effect `com.belisoful.fixture.<name>`. */
Hooks& hooks(const std::string& name);
void clear();

/*! The parameters of `kinds`. */
struct Kinds {
	ofxgrip::DoubleParam number, angle, scale;
	ofxgrip::Double2DParam position, pixels, pair;
	ofxgrip::Double3DParam triple;
	ofxgrip::IntegerParam whole;
	ofxgrip::Integer2DParam whole2;
	ofxgrip::Integer3DParam whole3;
	ofxgrip::RGBParam color;
	ofxgrip::RGBAParam colorAlpha;
	ofxgrip::BooleanParam toggle;
	ofxgrip::ChoiceParam choice;
	ofxgrip::StringParam named, text, custom;
	ofxgrip::BytesParam bytes;
	ofxgrip::ParametricParam curve;
	ofxgrip::ButtonParam button;
	ofxgrip::ParamHandle group;
	ofxgrip::DoubleParam numbered;
};
const Kinds& kinds();

/*! The parameters of `analysis`. `note` has no control. */
struct Analyzed {
	ofxgrip::DoubleParam level;
	ofxgrip::Double2DParam spot;
	ofxgrip::StringParam note;
};
Analyzed& analyzed();

/*! The feature of the latest instance with parameters, for the effects that have one. */
ofxgrip::Analysis* analysisOf(ofxgrip::ImageEffect& effect);
ofxgrip::PhysicsBake* bakeOf(ofxgrip::ImageEffect& effect);
ofxgrip::EffectWindow* windowOf(ofxgrip::ImageEffect& effect);

/*! The migrations `versioned` ran: from, to. */
std::vector<std::pair<unsigned, unsigned>>& migrations();

}  // namespace fixtures
