// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#pragma once

#import "AETestHost.h"

#include <algorithm>
#include <cmath>

/*! A straight color and its alpha as the host's premultiplied pixel. */
inline simd_float4 AEPixel(double r, double g, double b, double a)
{
	return simd_make_float4(static_cast<float>(r * a), static_cast<float>(g * a), static_cast<float>(b * a), static_cast<float>(a));
}

inline bool AENear(simd_float4 a, simd_float4 b, double accuracy)
{
	return static_cast<double>(simd_reduce_max(simd_abs(a - b))) <= accuracy;
}

#define AEAssertPixel(pixel, expected, accuracy)                                                                                                             \
	do {                                                                                                                                                     \
		const simd_float4 aeGot = (pixel);                                                                                                                   \
		const simd_float4 aeWant = (expected);                                                                                                               \
		XCTAssertTrue(AENear(aeGot, aeWant, accuracy), @"(%g %g %g %g) is not (%g %g %g %g)", double(aeGot.x), double(aeGot.y), double(aeGot.z), double(aeGot.w), \
			double(aeWant.x), double(aeWant.y), double(aeWant.z), double(aeWant.w));                                                                         \
	} while (false)

/*! Compares every pixel with a function of its place, and states the first one that differs. */
#define AEAssertImage(pixels, accuracy, ...)                                                                                              \
	do {                                                                                                                                  \
		FxGripTilePixels *aePixels = (pixels);                                                                                            \
		XCTAssertNotNil(aePixels);                                                                                                        \
		simd_float4 (^aeExpected)(NSInteger x, NSInteger y) = __VA_ARGS__;                                                                \
		const FxRect aeBounds = aePixels.bounds;                                                                                          \
		NSString *aeProblem = nil;                                                                                                        \
		for (NSInteger y = aeBounds.bottom; y < aeBounds.top && aeProblem == nil; ++y) {                                                  \
			for (NSInteger x = aeBounds.left; x < aeBounds.right && aeProblem == nil; ++x) {                                              \
				const simd_float4 got = [aePixels pixelAtX:x y:y];                                                                        \
				const simd_float4 want = aeExpected(x, y);                                                                                \
				if (!AENear(got, want, accuracy)) {                                                                                       \
					aeProblem = [NSString stringWithFormat:@"(%ld, %ld): (%g %g %g %g) is not (%g %g %g %g)", (long)x, (long)y, double(got.x), double(got.y), \
						double(got.z), double(got.w), double(want.x), double(want.y), double(want.z), double(want.w)];                     \
				}                                                                                                                         \
			}                                                                                                                             \
		}                                                                                                                                 \
		XCTAssertNil(aeProblem);                                                                                                          \
	} while (false)
