// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Host.hpp
	@brief What the imported code needs from FxPlug, without a name of FxPlug.
	@discussion OfxGrip's classes hold opaque handles of the host and pass them to `ofx/api`. Here a
	handle is a pointer to one of these interfaces, and FxPlug stands behind it
	(`bridge/src/FxPlugHost.mm`). The tests can put another object there.
*/
#pragma once

#include <ofxgrip/core/Error.hpp>
#include <ofxgrip/core/Image.hpp>
#include <ofxgrip/core/Services.hpp>
#include <ofxgrip/core/Types.hpp>

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! Named values, as a parameter states its label and its flags. */
class Properties {
public:
	virtual ~Properties() = default;
	virtual std::vector<double> numbers(std::string_view name) const = 0;
	virtual std::vector<std::string> strings(std::string_view name) const = 0;
	virtual Error setNumbers(std::string_view name, const std::vector<double>& values) = 0;
	virtual Error setStrings(std::string_view name, const std::vector<std::string>& values) = 0;
};

/*! One parameter of the effect. A value without a time is the one at the host's current time. */
class Parameter : public Properties {
public:
	virtual Error readNumbers(std::optional<Time> time, double* out, int count) const = 0;
	virtual Error writeNumbers(std::optional<Time> time, const double* values, int count) = 0;
	virtual Error readText(std::optional<Time> time, std::string& out) const = 0;
	virtual Error writeText(std::optional<Time> time, const std::string& text) = 0;
	virtual Error keyTimes(std::vector<Time>& out) const = 0;
	virtual Error deleteKey(Time time) = 0;
	virtual Error deleteAllKeys() = 0;
};

/*! One clip: the effect's own input, an image well, or the output. */
class Clip {
public:
	virtual ~Clip() = default;
	virtual const std::string& name() const noexcept = 0;
	virtual bool connected() const = 0;
	virtual ClipTiming timing() const = 0;
	virtual double pixelAspect() const = 0;
	virtual Components components() const = 0;
	/*! In canonical coordinates. Empty where FxPlug has not told the image's size. */
	virtual std::optional<RectD> regionOfDefinition(Time time) const = 0;
};

/*! The frames of an analysis, on the thread that runs the effect's change for them. */
class AnalysisFrames {
public:
	virtual ~AnalysisFrames() = default;
	/*! Whether the frames are for a pass over this clip. They serve one pass. */
	virtual bool serves(const std::string& clip) = 0;
	/*! Waits for a frame, which stays valid until the next call. False after the last one. */
	virtual bool next(ImageView& view, Time& time) = 0;
	/*! Whether the host ended the analysis early. */
	virtual bool aborted() const = 0;
};

/*! Set on the thread that describes an effect when the effect keeps an analysis. */
bool& analysisDeclared() noexcept;

/*! The project an effect object is in. */
class EffectHost {
public:
	virtual ~EffectHost() = default;
	virtual Parameter* parameter(const std::string& name) = 0;
	virtual Clip* clip(const std::string& name) = 0;

	virtual Time currentTime() const = 0;
	virtual std::pair<Time, Time> timeBounds() const = 0;
	virtual double frameRate() const = 0;
	virtual Error movePlayhead(Time time) = 0;
	/*! The size of the effect's image at full resolution, in square pixels. */
	virtual Point2D projectSize() const = 0;
	virtual double pixelAspect() const = 0;
	/*! The OpenFX name of the color space the frames are in. */
	virtual std::string colourspace() const = 0;

	/*! Whether FxPlug offers its parameter calls to this object. A render can run in an object
	    without them. */
	virtual bool hasParameters() const = 0;
	/*! Opens the parameters for a write outside a callback of the host, as one undo step. */
	virtual Error beginEdit(const std::string& name) = 0;
	virtual void endEdit() = 0;
	/*! Runs the sync of the effect's private data soon, on the main thread. */
	virtual void requestSync() = 0;
	virtual Error message(MessageKind kind, const std::string& text) = 0;
	/*! Asks for the frames of a clip. They come after the current change returns, which then runs again. A
	    `last` below `first` means the end of the clip. */
	virtual Error startAnalysis(const std::string& clip, Time first, Time last, bool backward) = 0;
	/*! The frames that wait for the calling thread, or null. */
	virtual AnalysisFrames* analysisFrames() = 0;
};

}  // namespace bridge
OFXGRIP_NAMESPACE_END
