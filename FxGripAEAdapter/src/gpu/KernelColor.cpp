// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/gpu/KernelColor.hpp>

AEGRIP_DECLARE_KERNEL(GripColorConvert);

AEGRIP_NAMESPACE_BEGIN

namespace {

// The identifiers of the kernel's metadata block.
constexpr ParameterId kRow0 = 1;
constexpr ParameterId kRow1 = 2;
constexpr ParameterId kRow2 = 3;
constexpr ParameterId kDecode = 4;
constexpr ParameterId kEncode = 5;
constexpr ParameterId kPremultiplied = 6;
constexpr ParameterId kGamut = 7;
constexpr ParameterId kBlueFirst = 8;

const KernelBuilds& builds()
{
	static const auto* built = new KernelBuilds(AEGRIP_KERNEL(GripColorConvert));
	return *built;
}

}  // namespace

const KernelRecord& colorConvertKernelRecord()
{
	return builds().record();
}

const KernelColorBuild* kernelColorBuild(GpuApi api)
{
	return builds().find(api);
}

KernelValueMap colorConvertValues(const ColorConversion& conversion, bool premultiplied, bool sourceIsBgra, bool destinationIsBgra)
{
	const ColorMatrix& m = conversion.matrix;
	KernelValueMap values;
	values[kRow0] = Value(RGB{m.at(0, 0), m.at(0, 1), m.at(0, 2)});
	values[kRow1] = Value(RGB{m.at(1, 0), m.at(1, 1), m.at(1, 2)});
	values[kRow2] = Value(RGB{m.at(2, 0), m.at(2, 1), m.at(2, 2)});
	values[kDecode] = Value(static_cast<int>(conversion.decode));
	values[kEncode] = Value(static_cast<int>(conversion.encode));
	values[kPremultiplied] = Value(premultiplied ? 1 : 0);
	values[kGamut] = Value(m == ColorMatrix::identity() ? 0 : 1);
	values[kBlueFirst] = Value((sourceIsBgra ? 1 : 0) + (destinationIsBgra ? 2 : 0));
	return values;
}

AEGRIP_NAMESPACE_END
