// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/effect/FrameImages.hpp>

#include <ofxgrip/ofx/api/Names.hpp>

#include <algorithm>
#include <cmath>

OFXGRIP_NAMESPACE_BEGIN

namespace {

constexpr Time kSameFrame = 1e-3;

InputImage inputOf(const FrameImage& image)
{
	InputImage input;
	input.clip = image.clip;
	input.time = image.time;
	input.connected = true;
	input.view = image.view;
	input.gpu = image.gpu;
	return input;
}

}  // namespace

const FrameImage* FrameImages::find(std::string_view clip, Time time) const noexcept
{
	const auto found = std::find_if(inputs.begin(), inputs.end(), [&](const FrameImage& image) { return image.clip == clip && (read != nullptr || std::abs(image.time - time) < kSameFrame); });
	return found == inputs.end() ? nullptr : &*found;
}

void FrameImages::fill(RenderFrame& frame, const std::vector<std::string>& clips, LogService& log) const
{
	frame.output = output.view;
	frame.outputGpu = output.gpu;
	const std::optional<Time> sourceTime = frame.snapshot.info().sourceTime;
	for (const std::string& clip : clips) {
		const Time time = sourceTime && clip == kClipSource ? std::floor(*sourceTime) : frame.args.time;
		if (const FrameImage* image = find(clip, time)) {
			frame.inputs.push_back(inputOf(*image));
			frame.inputs.back().time = time;
			continue;
		}
		InputImage none;
		none.clip = clip;
		none.time = time;
		frame.inputs.push_back(std::move(none));
	}
	frame.setFetcher([this, &log](std::string_view clip, Time time, InputImage& image) {
		const FrameImage* held = find(clip, time);
		if (held == nullptr) {
			// FxPlug delivers the frames named before the render, and no other.
			log.warning("The render reads frame " + std::to_string(time) + " of " + std::string(clip) + ", which framesNeeded did not name or the host did not deliver");
			return false;
		}
		if (read != nullptr) {
			(*read)[std::string(clip)].push_back({time, time});
		}
		image = inputOf(*held);
		image.time = time;
		return true;
	});
	frame.setPlaneFetcher([this](std::string_view clip, const PlaneRequest& request, InputImage& image) {
		const FrameImage* held = request.plane == nuke::kPlaneColour && request.view.value_or(0) == 0 && !inputs.empty() ? find(clip, request.time.value_or(image.time)) : nullptr;
		if (held == nullptr) {
			return false;
		}
		image = inputOf(*held);
		return true;
	});
}

OFXGRIP_NAMESPACE_END
