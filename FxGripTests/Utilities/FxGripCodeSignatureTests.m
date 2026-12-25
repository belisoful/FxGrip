/*!
	@file       FxGripCodeSignatureTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripCodeSignatureTests
	@abstract   Unit tests for the code-signature entitlement reader.
	@discussion Introduced in FxGrip 0.1.0. Each test builds an app bundle in a temporary directory around a copy of a system executable and signs it ad hoc with codesign, so the entitlements under test are known.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripCodeSignature.h>

@interface FxGripCodeSignatureTests : XCTestCase
@property (nonatomic, strong) NSURL *directory;
@end

@implementation FxGripCodeSignatureTests

- (void)setUp
{
	[super setUp];
	self.directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:NULL]);
}

- (void)tearDown
{
	[NSFileManager.defaultManager removeItemAtURL:self.directory error:NULL];
	[super tearDown];
}

#pragma mark Fixtures

/*! Writes an app bundle whose executable is a copy of a system tool. The copy keeps Apple's signature until the bundle is signed again. */
- (NSURL *)bundleNamed:(NSString *)name
{
	NSURL *bundle = [self.directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"app"] isDirectory:YES];
	NSURL *executables = [bundle URLByAppendingPathComponent:@"Contents/MacOS" isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:executables withIntermediateDirectories:YES attributes:nil error:NULL]);
	XCTAssertTrue([NSFileManager.defaultManager copyItemAtURL:[NSURL fileURLWithPath:@"/usr/bin/true"]
														  toURL:[executables URLByAppendingPathComponent:name] error:NULL]);
	NSDictionary *info = @{@"CFBundleIdentifier": [@"com.example." stringByAppendingString:name],
						   @"CFBundleExecutable": name,
						   @"CFBundlePackageType": @"APPL"};
	XCTAssertTrue([info writeToURL:[bundle URLByAppendingPathComponent:@"Contents/Info.plist"] error:NULL]);
	return bundle;
}

/*! Runs codesign and reports whether it succeeded. */
- (BOOL)runCodesignWithArguments:(NSArray<NSString *> *)arguments
{
	NSTask *task = NSTask.new;
	task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/codesign"];
	task.arguments = arguments;
	task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
	task.standardError = NSFileHandle.fileHandleWithNullDevice;
	if (![task launchAndReturnError:NULL]) {
		return NO;
	}
	[task waitUntilExit];
	return task.terminationStatus == 0;
}

/*! Signs a bundle ad hoc, with entitlements when given, or skips the test when codesign cannot run. */
- (void)signBundle:(NSURL *)bundle entitlements:(nullable NSDictionary *)entitlements
{
	NSMutableArray<NSString *> *arguments = @[@"--force", @"--sign", @"-"].mutableCopy;
	if (entitlements != nil) {
		NSURL *file = [self.directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"plist"]];
		XCTAssertTrue([entitlements writeToURL:file error:NULL]);
		[arguments addObjectsFromArray:@[@"--entitlements", file.path]];
	}
	[arguments addObject:bundle.path];
	if (![self runCodesignWithArguments:arguments]) {
		XCTSkip(@"codesign is unavailable, so no signed fixture can be built");
	}
}

#pragma mark Signed code

/*! @abstract A signature that carries entitlements returns them with their property-list types. */
- (void)testASignatureWithEntitlementsReturnsThem
{
	NSDictionary *entitlements = @{FxGripEntitlementAppSandbox: @YES,
								   FxGripEntitlementDisableLibraryValidation: @NO,
								   @"com.apple.security.application-groups": @[@"group.example"]};
	NSURL *bundle = [self bundleNamed:@"Entitled"];
	[self signBundle:bundle entitlements:entitlements];

	XCTAssertEqualObjects([FxGripCodeSignature entitlementsOfCodeAtURL:bundle], entitlements);
	XCTAssertEqualObjects([FxGripCodeSignature entitlementsOfBundle:[NSBundle bundleWithURL:bundle]], entitlements);
}

/*! @abstract The executable inside a signed bundle reports the bundle's entitlements. */
- (void)testTheExecutableOfASignedBundleReportsItsEntitlements
{
	NSDictionary *entitlements = @{FxGripEntitlementAppSandbox: @YES};
	NSURL *bundle = [self bundleNamed:@"Executable"];
	[self signBundle:bundle entitlements:entitlements];

	NSURL *executable = [bundle URLByAppendingPathComponent:@"Contents/MacOS/Executable"];
	XCTAssertEqualObjects([FxGripCodeSignature entitlementsOfCodeAtURL:executable], entitlements);
}

/*! @abstract A signature with no entitlements returns an empty dictionary, which differs from the nil of unsigned code. */
- (void)testASignatureWithoutEntitlementsReturnsAnEmptyDictionary
{
	NSURL *bundle = [self bundleNamed:@"Bare"];
	[self signBundle:bundle entitlements:nil];

	XCTAssertEqualObjects([FxGripCodeSignature entitlementsOfCodeAtURL:bundle], @{});
	XCTAssertEqualObjects([FxGripCodeSignature entitlementsOfBundle:[NSBundle bundleWithURL:bundle]], @{});
}

#pragma mark Unsigned code

/*! @abstract A bundle with no code signature returns nil. */
- (void)testAnUnsignedBundleReturnsNil
{
	NSURL *bundle = [self.directory URLByAppendingPathComponent:@"Unsigned.bundle" isDirectory:YES];
	NSURL *contents = [bundle URLByAppendingPathComponent:@"Contents" isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:contents withIntermediateDirectories:YES attributes:nil error:NULL]);
	XCTAssertTrue([@{@"CFBundleIdentifier": @"com.example.unsigned"} writeToURL:[contents URLByAppendingPathComponent:@"Info.plist"] error:NULL]);

	XCTAssertNil([FxGripCodeSignature entitlementsOfCodeAtURL:bundle]);
	XCTAssertNil([FxGripCodeSignature entitlementsOfBundle:[NSBundle bundleWithURL:bundle]]);
}

/*! @abstract An executable whose signature is removed returns nil. */
- (void)testAnExecutableWithItsSignatureRemovedReturnsNil
{
	NSURL *tool = [self.directory URLByAppendingPathComponent:@"tool"];
	XCTAssertTrue([NSFileManager.defaultManager copyItemAtURL:[NSURL fileURLWithPath:@"/usr/bin/true"] toURL:tool error:NULL]);
	if (![self runCodesignWithArguments:@[@"--remove-signature", tool.path]]) {
		XCTSkip(@"codesign is unavailable, so the signature cannot be removed");
	}
	XCTAssertNil([FxGripCodeSignature entitlementsOfCodeAtURL:tool]);
}

/*! @abstract A URL that holds no file returns nil. */
- (void)testAMissingFileReturnsNil
{
	XCTAssertNil([FxGripCodeSignature entitlementsOfCodeAtURL:[self.directory URLByAppendingPathComponent:@"Missing.app"]]);
}

/*! @abstract A file that is not code returns nil. */
- (void)testAFileThatIsNotCodeReturnsNil
{
	NSURL *text = [self.directory URLByAppendingPathComponent:@"notes.txt"];
	XCTAssertTrue([@"not code" writeToURL:text atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
	XCTAssertNil([FxGripCodeSignature entitlementsOfCodeAtURL:text]);
}

@end
