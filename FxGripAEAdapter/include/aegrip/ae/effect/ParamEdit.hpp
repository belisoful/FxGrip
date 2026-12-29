// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ParamEdit.hpp
	@brief Reading, writing, and showing parameters outside a render.

	Introduced in AEGrip 0.1.0. Adobe accepts a new value only while it reports a user's change or a
	click, drag, or key event. A hook that runs then receives a `ParamWriter`. No other hook does.
*/
#pragma once

#include <aegrip/ae/effect/ClipInfo.hpp>
#include <aegrip/ae/effect/HostTime.hpp>
#include <aegrip/ae/effect/InputFrames.hpp>
#include <aegrip/ae/effect/Instance.hpp>
#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/ae/host/HostProfile.hpp>

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! A keyframe of a parameter, by its layer time. Introduced in AEGrip 0.1.0. */
struct ParamKey {
	HostTime time;
	ParamValue value;
};

/*! A change of a parameter's keyframes: first the removals, then the keyframes to write. Introduced in
    AEGrip 0.1.0. */
struct ParamKeyEdit {
	bool removesAll{false};
	std::vector<HostTime> removed;
	/*! A keyframe at a time that has one already takes its place. */
	std::vector<ParamKey> written;
};

/*! What a parameter edit needs from the host. The bridge implements it. */
class ParamHost {
public:
	virtual ~ParamHost() = default;
	virtual const HostProfile& profile() const noexcept = 0;
	/*! The size in pixels of the layer the effect is on. */
	virtual Point2D layerSize() const = 0;
	/*! Reads the value at the host's current time. */
	virtual Error readCurrent(const ParamSpec& spec, int index, ParamValue& out) = 0;
	virtual Error write(const ParamSpec& spec, int index, const ParamValue& value) = 0;
	virtual Error setHidden(const ParamSpec& spec, int index, bool hidden) = 0;
	virtual Error setEnabled(const ParamSpec& spec, int index, bool enabled) = 0;
	virtual Error setName(const ParamSpec& spec, int index, const std::string& name) = 0;
	/*! Shows other labels in a popup, whose number can be smaller than the declared one. */
	virtual Error setEntries(const ParamSpec& spec, int index, const std::vector<PopupEntry>& entries);
	/*! Reads the value at a time. */
	virtual Error readAt(const ParamSpec& spec, int index, HostTime time, ParamValue& out) = 0;
	/*! The times of the parameter's keyframes, in order. Empty for a parameter without any. */
	virtual Result<std::vector<HostTime>> keyTimes(const ParamSpec& spec, int index) = 0;
	virtual Error editKeys(const ParamSpec& spec, int index, const ParamKeyEdit& edit);
	/*! The time of the command. */
	virtual HostTime currentTime() const = 0;
	/*! The frames per second of the composition or the sequence. */
	virtual Rational frameRate() const = 0;
	/*! How long the layer is. */
	virtual HostTime duration() const = 0;
	/*! The width of a layer pixel over its height. */
	virtual double pixelAspect() const { return 1; }
	/*! The clip the effect is on. */
	virtual std::optional<ClipInfo> clip() const { return std::nullopt; }
	/*! Shows a text to the user after the command. A later text replaces it. */
	virtual void showMessage(std::string text) = 0;
	/*! Lends a frame of the effect's input at a layer time. */
	virtual Error readInput(HostTime time, const InputUse& use);
	/*! Never null. */
	virtual std::unique_ptr<ProgressDialog> startProgress(const std::string& title);
	/*! Moves the time marker of the composition to a layer time. */
	virtual Error movePlayhead(HostTime time);
	/*! Where the layers start that have this effect, in layer times. */
	virtual Result<std::vector<HostTime>> effectStarts();
	/*! Shows the host's color picker, and waits for the user. Nothing for a cancel. */
	virtual Result<std::optional<RGB>> pickColor(const std::string& title, const RGB& start);
};

/*! Reads the parameters' current values. */
class ParamReader {
public:
	ParamReader(const ParamTable& params, ParamHost& host) : params_(params), host_(host) {}

	/*! The current value. A parameter the host does not offer gives its default. A failure of the host
	    throws. */
	template <typename Handle>
	typename Handle::ValueType value(Handle handle) const
	{
		using V = typename Handle::ValueType;
		const ParamValue found = read(handle.id);
		if constexpr (Handle::kType == ParamType::Arbitrary) {
			return *static_cast<const V*>(found.arbitrary.get());
		} else {
			return found.value.template as<V>();
		}
	}
	/*! The key of the chosen popup entry. */
	std::string entry(PopupParam popup) const;
	const HostProfile& profile() const noexcept { return host_.profile(); }

	/*! The value of a parameter by its disk ID, for code that works on any declaration. An undeclared ID
	    throws, here and below. */
	ParamValue read(ParameterId id) const;
	/*! The value at a time. */
	ParamValue readAt(ParameterId id, HostTime time) const;
	/*! The times of a parameter's keyframes. An error where the host does not tell. */
	Result<std::vector<HostTime>> keyTimes(ParameterId id) const;
	/*! The time of the command. */
	HostTime currentTime() const { return host_.currentTime(); }
	/*! The frames per second of the composition or the sequence. */
	Rational frameRate() const { return host_.frameRate(); }
	/*! How long the layer is. */
	HostTime duration() const { return host_.duration(); }
	/*! The size in pixels of the layer the effect is on. */
	Point2D layerSize() const { return host_.layerSize(); }
	/*! The width of a layer pixel over its height. */
	double pixelAspect() const { return host_.pixelAspect(); }
	/*! The clip of the sequence the effect is on. Nothing in a host without clips. */
	std::optional<ClipInfo> clip() const { return host_.clip(); }
	const ParamTable& table() const noexcept { return params_; }

protected:
	const ParamSpec& spec(ParameterId id) const;
	ParamValue accepted(const ParamSpec& spec, ParamValue value) const;
	const ParamTable& params_;
	ParamHost& host_;
};

/*! Reads and writes the parameters' current values. */
class ParamWriter : public ParamReader {
public:
	using ParamReader::ParamReader;

	/*! Writes a value, brought into the parameter's range. The user can undo it.

		@return An error where the host does not keep a written value (Q-PPRO-001). */
	template <typename Handle>
	Error set(Handle handle, typename Handle::ValueType value)
	{
		if constexpr (Handle::kType == ParamType::Arbitrary) {
			return write(handle.id, {{}, std::make_shared<const typename Handle::ValueType>(std::move(value))});
		} else {
			return write(handle.id, {Value(std::move(value)), nullptr});
		}
	}
	/*! Chooses a popup entry by its key. */
	Error setEntry(PopupParam popup, std::string_view key);
	/*! Writes the value of a parameter by its disk ID. */
	Error write(ParameterId id, ParamValue value);
	/*! Replaces the keyframes of a parameter. Without any keys the parameter has no keyframes afterwards, and
	    the host decides which value remains. The host chooses how the value moves between two of them. The
	    user can undo it as one step.

		@return An error for a layer, a path, or an arbitrary value, for a parameter that does not animate,
		and in a host without such a function, as Premiere Pro. The keyframes then stay. Introduced in
		AEGrip 0.1.0. */
	template <typename Handle>
	Error setKeys(Handle handle, const std::vector<std::pair<HostTime, typename Handle::ValueType>>& keys)
	{
		ParamKeyEdit edit{true, {}, {}};
		for (const auto& [time, value] : keys) {
			edit.written.push_back({time, {Value(value), nullptr}});
		}
		return editKeys(handle.id, std::move(edit));
	}
	/*! Changes the keyframes of a parameter by its disk ID. The errors are those of `setKeys`. Introduced in
	    AEGrip 0.1.0. */
	Error editKeys(ParameterId id, ParamKeyEdit edit);
	/*! Shows a text to the user after the command. A later text replaces it, and an error does too. Adobe
	    cuts it at 255 bytes. */
	void showMessage(std::string text) { host_.showMessage(std::move(text)); }
	/*! Lets the user pick a color in the host's own window. The call returns after the user closed it.

		@return Nothing for a cancel, and an error in a host without such a window (Q-PPRO-010). Introduced in
		AEGrip 0.1.0. */
	Result<std::optional<RGB>> pickColor(const std::string& title, const RGB& start) { return host_.pickColor(title, start); }
};

/*! A user's change of a parameter, or a click on a button. */
class ParamChange : public ParamWriter {
public:
	ParamChange(ParameterId changed, Instance& instance, const ParamTable& params, ParamHost& host)
	: ParamWriter(params, host), changed_(changed), instance_(instance)
	{
	}
	/*! The parameter that changed. */
	ParameterId changed() const noexcept { return changed_; }
	/*! Whether a parameter is the one that changed. */
	template <typename Handle>
	bool is(Handle handle) const noexcept
	{
		return handle.id == changed_;
	}
	Instance& instance() noexcept { return instance_; }

	/*! Lends a frame of the effect's input at a layer time: the layer in full size with the effects before
	    this one. It takes as long as a render, so read frames only for a click that asks for them. Q-AE-014
	    says why the size is stated. The channels are in the host's order, which `channelIndex` reads.

		@return The error of `use`, `Cancelled` when the user stopped the render, or an error where the host
		has no such function, as in Premiere Pro. */
	Error readInput(HostTime time, const InputUse& use) { return host_.readInput(time, use); }
	/*! A progress window for a long analysis. After Effects shows one at a time, and only once the work
	    takes a while. Where the host has none, the object shows nothing and never cancels. */
	std::unique_ptr<ProgressDialog> startProgress(const std::string& title) { return host_.startProgress(title); }
	/*! Moves the time marker of the composition to a time of this layer, which can lie outside of it. The
	    user can undo it. An error in a host without compositions, such as Premiere Pro. */
	Error movePlayhead(HostTime time) { return host_.movePlayhead(time); }
	/*! The start of each layer of the composition that has this effect, from the top of the timeline. This
	    layer is among them, and a layer counts once for each time the effect is on it. The times are of this
	    layer, so one before its first frame is negative. An error in a host without compositions. */
	Result<std::vector<HostTime>> effectStarts() { return host_.effectStarts(); }

private:
	ParameterId changed_;
	Instance& instance_;
};

/*! Changes how parameters look. Adobe forbids a change of a value here. */
class ParamAppearance : public ParamReader {
public:
	using ParamReader::ParamReader;

	template <typename Handle>
	Error setHidden(Handle handle, bool hidden)
	{
		return hide(handle.id, hidden);
	}
	/*! @return An error where the host shows no disabled state (Q-PPRO-003). */
	template <typename Handle>
	Error setEnabled(Handle handle, bool enabled)
	{
		return enable(handle.id, enabled);
	}
	/*! @return An error where the host ignores a new name (Q-PPRO-003), or for a name above 31 bytes. */
	template <typename Handle>
	Error setName(Handle handle, const std::string& name)
	{
		return rename(handle.id, name);
	}

	/*! Shows other entries in a popup, such as the ones that fit the choice in another popup. The project
	    keeps the row of the user's choice, so the declaration states as many entries as the longest list has,
	    and its keys name the rows.

		@return An error for more entries than the declaration has, for an empty list, for fewer than the row
		that is chosen, and where the host ignores new labels (Q-PPRO-003). */
	Error setEntries(PopupParam popup, const std::vector<PopupEntry>& entries);

	/*! The same by a disk ID. */
	Error hide(ParameterId id, bool hidden);
	Error enable(ParameterId id, bool enabled);
	Error rename(ParameterId id, const std::string& name);
};

AEGRIP_NAMESPACE_END
