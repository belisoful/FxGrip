// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FixtureEffects.hpp"

using namespace aegrip;
using fixtures::Kind;

@interface InstanceTests : XCTestCase
@end

@implementation InstanceTests {
	AETestHost *_host;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_host.painter = ^(simd_float4 *pixel, NSInteger, NSInteger) { *pixel = simd_make_float4(0.5F, 0.5F, 0.5F, 1); };
	fixtures::onClick = {};
	fixtures::onUpdate = {};
}

- (Instance)storedIn:(AETestHost *)host
{
	const Bytes stored = [FxGripAEEffect storedInstanceInParameterData:host[9998].value.firstObject];
	XCTAssertFalse(stored.empty());
	return Instance::restore(stored, ((FxGripAEEffect *)host.effect).declaration->descriptor().sequenceType);
}

- (void)count:(AETestHost *)host
{
	fixtures::onClick = [](ParamChange &change) {
		++change.instance().edit<fixtures::Counter>().count;
		return Error::none();
	};
	AEClick(host, Kind::Button);
}

- (void)testDataReachesTheRenderAndTheProject
{
	FxGripTileableEffect *effect = [_host addEffect:@"Every Kind"];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	XCTAssertEqual(fixtures::seen().count, 0u);
	[self count:_host];
	[self count:_host];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	XCTAssertEqual(fixtures::seen().count, 2u);
	XCTAssertEqual([self storedIn:_host].data<fixtures::Counter>().count, 2u);
}

- (void)testDataComesBackWithTheProject
{
	std::string identifier;
	@autoreleasepool {
		[_host addEffect:@"Every Kind"];
		[self count:_host];
		identifier = [self storedIn:_host].id();
	}
	AETestHost *next = [_host copyOfProject];
	[_host.parameters removeAllObjects];
	_host = nil;
	AEWait();
	FxGripTileableEffect *effect = [next openEffect:@"Every Kind"];
	XCTAssertTrue([self storedIn:next].id() == identifier);
	XCTAssertNotNil([next renderEffect:effect frame:0]);
	XCTAssertEqual(fixtures::seen().count, 1u);
}

- (void)testACopyGetsItsOwnIdentifier
{
	FxGripTileableEffect *first = [_host addEffect:@"Every Kind"];
	[self count:_host];
	AETestHost *copy = [_host copyOfProject];
	FxGripTileableEffect *second = [copy openEffect:@"Every Kind"];
	const std::string identifier = [self storedIn:_host].id();
	const std::string other = [self storedIn:copy].id();
	XCTAssertNotEqual(identifier, other);
	XCTAssertEqual([FxGripAEEffect effectWithInstanceIdentifier:identifier], first);
	XCTAssertEqual([FxGripAEEffect effectWithInstanceIdentifier:other], second);
	[self count:copy];
	XCTAssertEqual([self storedIn:copy].data<fixtures::Counter>().count, 2u);
	XCTAssertEqual([self storedIn:_host].data<fixtures::Counter>().count, 1u);
}

- (void)testPathMasterCountsItsColorChanges
{
	[_host addEffect:@"PathMaster (AEGrip)"];
	const Bytes before = [self storedIn:_host].flatten();
	AEChange(_host, 6, @[ @0.5 ]);
	XCTAssertTrue([self storedIn:_host].flatten() == before);
	AEChange(_host, 2, @[ @0, @1, @0 ]);
	XCTAssertFalse([self storedIn:_host].flatten() == before);
}

- (void)testDataThatCannotBeReadStartsAnew
{
	[_host addEffect:@"Every Kind"];
	NSMutableDictionary *data = [_host[9998].value.firstObject mutableCopy];
	NSMutableDictionary *record = [data[@9998] mutableCopy];
	XCTAssertNotNil(record[@"aegrip"]);
	record[@"aegrip"] = [@"AEFX nonsense" dataUsingEncoding:NSUTF8StringEncoding];
	data[@9998] = record;
	AETestHost *next = [_host copyOfProject];
	next[9998].value = @[ data ];
	FxGripTileableEffect *effect = [next openEffect:@"Every Kind"];
	XCTAssertNotNil([next renderEffect:effect frame:0]);
	XCTAssertEqual(fixtures::seen().count, 0u);
}

/*! The third parameter of the example is off in a project that does not know it, although it starts on. */
- (void)testAParameterTheProjectDoesNotKnow
{
	[_host addEffect:@"Resizer (AEGrip)"];
	XCTAssertEqualObjects(_host[3].value, @[ @YES ]);
	NSMutableDictionary *data = [_host[9998].value.firstObject mutableCopy];
	NSMutableDictionary *record = [data[@9998] mutableCopy];
	NSMutableData *stored = [record[@"aegrip"] mutableCopy];
	// After "AEFX", a version of two bytes and a count of four come the identifiers.
	std::uint32_t third = 0;
	[stored getBytes:&third range:NSMakeRange(18, 4)];
	XCTAssertEqual(third, 3u);
	third = 77;
	[stored replaceBytesInRange:NSMakeRange(18, 4) withBytes:&third];
	record[@"aegrip"] = stored;
	data[@9998] = record;
	AETestHost *next = [_host copyOfProject];
	next[9998].value = @[ data ];
	[next openEffect:@"Resizer (AEGrip)"];
	XCTAssertEqualObjects(next[3].value, @[ @NO ]);

	AETestHost *known = [_host copyOfProject];
	[known openEffect:@"Resizer (AEGrip)"];
	XCTAssertEqualObjects(known[3].value, @[ @YES ]);
}

- (void)testAnEffectOutsideADocumentRenders
{
	// A browser's thumbnail renders before the effect belongs to a project.
	Class made = [AETestHost classOfEffect:@"Every Kind"];
	FxGripTileableEffect *effect = [[made alloc] initWithAPIManager:_host];
	_host.effect = effect;
	NSError *error = nil;
	XCTAssertTrue([effect addParametersWithError:&error]);
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	XCTAssertEqual(fixtures::seen().number, 1.5);
}

@end
