// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Actions.hpp
	@brief The arguments of an effect's hooks.
	@discussion The FxPlug form of OfxGrip's header. The structs are OfxGrip's. FxPlug's method calls
	fill them (`bridge/src/InstanceActions.cpp`), so there is no action string and no property to read.
*/
#pragma once

#include <ofxgrip/bridge/Config.hpp>
#include <ofxgrip/core/Image.hpp>
#include <ofxgrip/core/Types.hpp>
#include <ofxgrip/ofx/api/PropertySet.hpp>

#include <string>
#include <string_view>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

enum class Action : std::uint8_t {
	Unknown = 0,
	Load,
	Unload,
	Describe,
	DescribeInContext,
	CreateInstance,
	DestroyInstance,
	InstanceChanged,
	BeginInstanceChanged,
	EndInstanceChanged,
	BeginInstanceEdit,
	EndInstanceEdit,
	PurgeCaches,
	SyncPrivateData,
	GetRegionOfDefinition,
	GetRegionsOfInterest,
	GetTimeDomain,
	GetFramesNeeded,
	GetClipPreferences,
	IsIdentity,
	Render,
	BeginSequenceRender,
	EndSequenceRender,
	GetOutputColourspace,
	OpenGLContextAttached,
	OpenGLContextDetached,
	InteractDraw,
	InteractPenMotion,
	InteractPenDown,
	InteractPenUp,
	InteractKeyDown,
	InteractKeyUp,
	InteractKeyRepeat,
	InteractGainFocus,
	InteractLoseFocus,
	Dialog,
};

/*! The render action's arguments. Render scale and field come from here, never from an image
    (Q-OFX-ANY-016). `gpu` is the API the host enabled for this render, with its queue. */
struct RenderArgs {
	Time time{0};
	Point2D renderScale{1, 1};
	RectI renderWindow;
	Field field{Field::None};
	bool draft{false};
	bool interactive{false};
	bool sequentialStatus{false};
	bool interactiveStatus{false};
	GpuApi gpu{GpuApi::None};
	void* gpuQueue{nullptr};      /*!< `id<MTLCommandQueue>`, `cudaStream_t`, or `cl_command_queue`. */
	bool openGLEnabled{false};
	int resolveSourceFrame{-1};
	int resolveEye{0};
	bool resolvePlanar{false};    /*!< The images are planar. Introduced in OfxGrip 0.5.0. */
	/*! The view and the planes a host with Nuke's extensions renders. No plane means the color.
	    Introduced in OfxGrip 0.5.0. */
	int nukeView{0};
	std::vector<std::string> nukePlanes;
};

/*! The begin- and end-sequence-render arguments. */
struct SequenceRenderArgs {
	Time firstFrame{0};
	Time lastFrame{0};
	double frameStep{1};
	bool interactive{false};
	Point2D renderScale{1, 1};
	bool sequentialStatus{false};
	bool interactiveStatus{false};
	bool draft{false};
	GpuApi gpu{GpuApi::None};
	void* gpuQueue{nullptr};
};

/*! The is-identity arguments. */
struct IsIdentityArgs {
	Time time{0};
	Point2D renderScale{1, 1};
	RectI renderWindow;
	Field field{Field::None};
};

/*! The instance-changed arguments. */
struct InstanceChangedArgs {
	bool isClip{false};
	std::string name;
	ChangeReason reason{ChangeReason::UserEdited};
	Time time{0};
	Point2D renderScale{1, 1};
};

/*! The region-of-definition and regions-of-interest arguments. */
struct RegionArgs {
	Time time{0};
	Point2D renderScale{1, 1};
	RectD regionOfInterest;   /*!< Filled for regions of interest only. */
};

/*! What the host states about a new instance. */
struct CreateInstanceArgs {
	std::string resolvePage;  /*!< `Edit`, `Color`, or `Fusion` on Resolve (Q-RESOLVE-029). Empty on other hosts. */
};

/*! The name of the double parameter OpenFX requires in a context, or null: `Transition` in a
    transition and `SourceTime` in a retimer. The adapter declares it as a parameter of the user,
    because FxPlug controls neither. */
const char* requiredParameterName(EffectKind context) noexcept;

OFXGRIP_NAMESPACE_END
