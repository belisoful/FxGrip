// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// SmartyPants: what the After Effects SDK's SmartyPants sample does. It inverts a channel of the picture's red,
// green, and blue, of its hue, lightness, and saturation, or of its brightness and two color differences.
//
// Shows a popup with separators, flags that depend on the parameters (`dynamicFlags`), and color under zero
// alpha. As in the sample, a new background color of the composition renders the frame again, although the
// picture does not use it (`PreRender::background`).
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <cmath>
#include <string>

using namespace aegrip;

namespace {

class SmartyPants final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "SmartyPants (AEGrip)";
		descriptor.matchName = "BELI SmartyPants";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
		descriptor.readsTransparentPixels = true;
		descriptor.dynamicFlags = true;
		descriptor.mixesDependencies = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		channel_ = params.popup(1, "Channel", {
			{"rgb", "RGB"}, {"red", "Red"}, {"green", "Green"}, {"blue", "Blue"}, PopupEntry::separator(),
			{"hls", "HLS"}, {"hue", "Hue"}, {"lightness", "Lightness"}, {"saturation", "Saturation"}, PopupEntry::separator(),
			{"yiq", "YIQ"}, {"luminance", "Luminance"}, {"inPhase", "In Phase Chrominance"}, {"quadrature", "Quadrature Chrominance"}, PopupEntry::separator(),
			{"alpha", "Alpha"},
		});
		blend_ = params.floatSlider(2, "Blend with Original").range(0, 100).display(SliderDisplay::Percent);
	}
	Error dynamicFlags(const ParamReader& params, DynamicFlags& flags) const override
	{
		// Only an inverted alpha shows the color of a transparent pixel.
		flags.readsTransparentPixels = params.entry(channel_) == "alpha";
		return Error::none();
	}
	Error preRender(PreRender& pre) const override
	{
		static_cast<void>(pre.background());
		return Effect::preRender(pre);
	}
	Error render(const RenderFrame& frame) const override
	{
		const std::string& channel = frame.entry(channel_);
		const auto blend = static_cast<float>(frame.value(blend_) / 100);
		const bool clips = frame.info().depth != BitDepth::Float;
		const Work work = workOf(channel);
		return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) {
			if (work.space == Space::Alpha) {
				return PixelF{in.r, in.g, in.b, 1 - in.a};
			}
			const PixelF out = work.space == Space::Rgb ? invertRgb(in, work) : work.space == Space::Hls ? invertHls(in, work) : invertYiq(in, work);
			const auto mix = [&](float a, float b) {
				const float c = a + (b - a) * blend;
				return clips ? std::clamp(c, 0.0f, 1.0f) : c;
			};
			return PixelF{mix(out.r, in.r), mix(out.g, in.g), mix(out.b, in.b), in.a};
		});
	}

private:
	enum class Space { Rgb, Hls, Yiq, Alpha };
	/*! The color model and which of its three channels to invert. */
	struct Work {
		Space space;
		bool first;
		bool second;
		bool third;
	};
	static Work workOf(const std::string& channel)
	{
		const auto pick = [&](Space space, const char* all, const char* a, const char* b, const char* c) {
			return Work{space, channel == all || channel == a, channel == all || channel == b, channel == all || channel == c};
		};
		for (const Work& work : {pick(Space::Rgb, "rgb", "red", "green", "blue"), pick(Space::Hls, "hls", "hue", "lightness", "saturation"), pick(Space::Yiq, "yiq", "luminance", "inPhase", "quadrature")}) {
			if (work.first || work.second || work.third) {
				return work;
			}
		}
		return {Space::Alpha, true, true, true};
	}
	static PixelF invertRgb(const PixelF& in, const Work& work) noexcept { return {work.first ? 1 - in.r : in.r, work.second ? 1 - in.g : in.g, work.third ? 1 - in.b : in.b, in.a}; }
	/*! Works on colors from 0 to 1. A brighter one counts as 1. */
	static PixelF invertHls(const PixelF& in, const Work& work) noexcept
	{
		const float r = std::clamp(in.r, 0.0f, 1.0f);
		const float g = std::clamp(in.g, 0.0f, 1.0f);
		const float b = std::clamp(in.b, 0.0f, 1.0f);
		const float most = std::max({r, g, b});
		const float least = std::min({r, g, b});
		const float range = most - least;
		float lightness = (most + least) / 2;
		float saturation = range > 0 ? range / (1 - std::abs(2 * lightness - 1)) : 0;
		float hue = 0;
		if (range > 0) {
			hue = most == r ? (g - b) / range : most == g ? (b - r) / range + 2 : (r - g) / range + 4;
		}
		if (work.first) {
			hue = 3 - hue;
		}
		if (work.second) {
			lightness = 1 - lightness;
		}
		if (work.third) {
			saturation = 1 - saturation;
		}
		const float chroma = saturation * std::min(lightness, 1 - lightness);
		// Each color stands two steps from the next on a circle of six.
		const auto level = [&](float center) {
			float d = std::fmod(hue - center, 6.0f);
			d = std::abs(d < -3 ? d + 6 : d > 3 ? d - 6 : d);
			return lightness + chroma * (2 * std::clamp(2 - d, 0.0f, 1.0f) - 1);
		};
		return {level(0), level(2), level(4), in.a};
	}
	static PixelF invertYiq(const PixelF& in, const Work& work) noexcept
	{
		// The matrix of the NTSC television standard, and its inverse.
		float y = 0.299f * in.r + 0.587f * in.g + 0.114f * in.b;
		float i = 0.595716f * in.r - 0.274453f * in.g - 0.321263f * in.b;
		float q = 0.211456f * in.r - 0.522591f * in.g + 0.311135f * in.b;
		y = work.first ? 1 - y : y;
		i = work.second ? -i : i;
		q = work.third ? -q : q;
		return {y + 0.9563f * i + 0.6210f * q, y - 0.2721f * i - 0.6474f * q, y - 1.1070f * i + 1.7046f * q, in.a};
	}

	PopupParam channel_;
	FloatSliderParam blend_;
};

}  // namespace

AEGRIP_EFFECT(SmartyPants)
