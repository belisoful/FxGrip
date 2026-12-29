// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  HostValue.hpp
	@brief Parameter values between FxPlug's units and AEGrip's.

	- Float slider → the same number. One that shows percent is an FxPlug percent slider, where 1 is 100.
	- Angle → degrees clockwise in AEGrip. FxPlug declares degrees counterclockwise and reads radians.
	- Popup → from 1 in AEGrip, from 0 in FxPlug.
	- Point → pixels of the layer from its top left corner in AEGrip. FxPlug counts the width and the height
	  as 1, from the bottom left corner.
	- 3D point → a point and a slider for the depth, where 1 is the height of the layer.
	- Arbitrary → an `FxGripAEValue`, the flat form with the names that find its type.
*/
#pragma once

#include "HostFramework.hpp"

#include <aegrip/ae/effect/EffectDescriptor.hpp>
#include <aegrip/ae/effect/HostTime.hpp>
#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/core/Codec.hpp>
#include <aegrip/core/Path.hpp>

#include <array>
#include <string>

/*! The value of a parameter whose type the effect defines. */
@interface FxGripAEValue : NSObject <NSSecureCoding, NSCopying, FxCustomParameterInterpolation_v2>
- (nonnull instancetype)initWithBytes:(nonnull NSData *)bytes matchName:(nonnull NSString *)matchName parameterID:(UInt32)parameterID NS_DESIGNATED_INITIALIZER;
- (nonnull instancetype)init NS_UNAVAILABLE;
/*! The value's flat form. */
@property (readonly, nonnull) NSData *bytes;
@property (readonly, nonnull) NSString *matchName;
/*! The declared identifier of the parameter. */
@property (readonly) UInt32 parameterID;
@end

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! A value in FxPlug's units, which do not depend on the size of the layer. */
struct HostValue {
	std::array<double, 3> numbers{};
	Bytes flat;
	bool operator==(const HostValue&) const = default;
	void encode(ByteWriter& writer) const;
	static bool decode(ByteReader& reader, HostValue& out);
};

/*! Nothing in `arbitrary` where the stored bytes cannot be read. The effect then gets its default. */
ParamValue toParamValue(const ParamSpec& spec, const HostValue& value, Point2D layerSize);
HostValue toHostValue(const ParamSpec& spec, const ParamValue& value, Point2D layerSize);
/*! The value a new effect has. */
HostValue defaultHostValue(const ParamSpec& spec);

Error readHost(id<FxParameterRetrievalAPI_v6> _Nullable api, const ParamSpec& spec, CMTime time, HostValue& out);
Error writeHost(id<FxParameterSettingAPI_v5> _Nullable api, const ParamSpec& spec, const std::string& matchName, CMTime time, const HostValue& value);

/*! A path in pixels of the full-size image, y up, as FxPlug counts. Empty for a parameter without a path. */
Error readHostPath(id<FxGripAPIAccessing> _Nonnull apis, const ParamSpec& spec, CMTime time, PathData& out);
/*! The path in the pixels of a render, y down. */
PathData toLayerPath(const PathData& path, Point2D scale, double layerHeight);

/*! Adds the parameters of an effect to the plug-in. */
Error addParameters(id<FxGripAPIAccessing> _Nonnull apis, const ParamTable& params, const HostProfile& profile, const EffectDescriptor& effect);

/*! AEGrip counts a time from the start of the layer, and FxPlug from an origin of the host's. A host can
	round a frame's time to its timescale. Such a time becomes the exact start of the frame. */
HostTime toHostTime(CMTime time, CMTime origin, Rational frameRate) noexcept;
CMTime toCMTime(HostTime time, CMTime origin) noexcept;

NSData* _Nonnull toNSData(const Bytes& bytes);
Bytes toBytes(NSData* _Nullable data);

/*! The entries of a menu as FxPlug takes them. */
NSArray<NSString*>* _Nonnull menuEntries(const std::vector<PopupEntry>& entries);

}  // namespace fxplug

AEGRIP_NAMESPACE_END
