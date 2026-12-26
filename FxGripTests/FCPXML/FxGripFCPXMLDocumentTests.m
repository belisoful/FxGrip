/*!
	@file       FxGripFCPXMLDocumentTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLDocumentTests
	@abstract   Tests the FCPXML document: parsing, structure, lookup, validation, and writing.
	@discussion Introduced in FxGrip 0.1.0. The tests parse a representative project the way Final Cut Pro
	            exports it, round-trip it through bytes and through a `.fcpxmld` package, build a document
	            from scratch, validate against the schema, and validate against the installed DTD when
	            Final Cut Pro is present. The template form tests read `Fixtures/TemplateExport.fcpxml`,
	            cut from the document Final Cut Pro 13.0.1 exported for an FxGrip effect under a Motion
	            template, with the home folder replaced. The value encoding tests read its color
	            and its two custom values as Final Cut Pro wrote them.
*/

#import <XCTest/XCTest.h>
#import <CoreMedia/CoreMedia.h>
#import <FxGrip/FxGripFCPXMLDocument.h>
#import <FxGrip/FxGripFCPXMLParam.h>
#import <FxGrip/FxGripFCPXMLFilter.h>
#import <FxGrip/FxGripFCPXMLStoryElement.h>
#import <FxGrip/FxGripFinalCutPro.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripFCPXMLResources.h>
#import <FxGrip/FxGripFCPXMLValue.h>
#import <FxGrip/FxGripPreset+FCPXML.h>
#import <FxGrip/NSDictionary+FxGripTileableEffect.h>
#import <FxGrip/FxGripDictionary.h>

static NSString *const kFxGripFCPXMLSampleProject =
@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
@"<!DOCTYPE fcpxml>\n"
@"<fcpxml version=\"1.14\">\n"
@"  <import-options>\n"
@"    <option key=\"copy assets\" value=\"0\"/>\n"
@"  </import-options>\n"
@"  <resources>\n"
@"    <format id=\"r1\" name=\"FFVideoFormat1080p2997\" frameDuration=\"1001/30000s\" width=\"1920\" height=\"1080\" colorSpace=\"1-1-1 (Rec. 709)\"/>\n"
@"    <asset id=\"r2\" name=\"Clip\" uid=\"ASSET-1\" start=\"0s\" duration=\"600600/30000s\" hasVideo=\"1\" format=\"r1\" hasAudio=\"1\" audioSources=\"1\" audioChannels=\"2\" audioRate=\"48000\">\n"
@"      <media-rep kind=\"original-media\" sig=\"ASSET-1\" src=\"file:///Users/me/Movies/Clip.mov\"/>\n"
@"      <metadata>\n"
@"        <md key=\"com.apple.proapps.studio.reel\" value=\"A001\"/>\n"
@"      </metadata>\n"
@"    </asset>\n"
@"    <effect id=\"r3\" name=\"Grip Glow\" uid=\"FxPlug:11111111-2222-3333-4444-555555555555\"/>\n"
@"    <effect id=\"r4\" name=\"Basic Title\" uid=\"~/Titles.localized/Bumper:Opener.localized/Basic Title.localized/Basic Title.moti\"/>\n"
@"  </resources>\n"
@"  <library location=\"file:///Users/me/Movies/Lib.fcpbundle/\">\n"
@"    <event name=\"Day 1\" uid=\"EVENT-1\">\n"
@"      <project name=\"Cut\" uid=\"PROJECT-1\" modDate=\"2026-10-10 12:00:00 +0000\">\n"
@"        <sequence format=\"r1\" duration=\"600600/30000s\" tcStart=\"0s\" tcFormat=\"NDF\" audioLayout=\"stereo\" audioRate=\"48k\">\n"
@"          <spine>\n"
@"            <asset-clip ref=\"r2\" offset=\"0s\" name=\"Clip\" duration=\"600600/30000s\" tcFormat=\"NDF\">\n"
@"              <adjust-transform position=\"0 0\" scale=\"1 1\"/>\n"
@"              <title ref=\"r4\" lane=\"1\" offset=\"30030/30000s\" name=\"Opener\" duration=\"120120/30000s\">\n"
@"                <text>\n"
@"                  <text-style ref=\"ts1\">Hello</text-style>\n"
@"                </text>\n"
@"                <text-style-def id=\"ts1\">\n"
@"                  <text-style font=\"Helvetica\" fontSize=\"72\" fontColor=\"1 1 1 1\" bold=\"1\" alignment=\"center\"/>\n"
@"                </text-style-def>\n"
@"              </title>\n"
@"              <marker start=\"60060/30000s\" duration=\"1001/30000s\" value=\"Check\" completed=\"0\"/>\n"
@"              <keyword start=\"0s\" duration=\"600600/30000s\" value=\"Interview\"/>\n"
@"              <filter-video ref=\"r3\" name=\"Grip Glow\" nameOverride=\"Soft Glow\">\n"
@"                <param name=\"Amount\" key=\"1\" value=\"0.5\">\n"
@"                  <keyframeAnimation>\n"
@"                    <keyframe time=\"0s\" value=\"0\"/>\n"
@"                    <keyframe time=\"30030/30000s\" value=\"1\" interp=\"easeIn\"/>\n"
@"                  </keyframeAnimation>\n"
@"                </param>\n"
@"                <param name=\"Tint\" key=\"2\" value=\"1 0.5 0.25 1\"/>\n"
@"                <param name=\"Center\" key=\"3\" value=\"0.25 -0.25\"/>\n"
@"                <param name=\"Enabled\" key=\"4\" value=\"1\"/>\n"
@"                <param name=\"Label\" key=\"5\" value=\"Hello\"/>\n"
@"              </filter-video>\n"
@"            </asset-clip>\n"
@"          </spine>\n"
@"        </sequence>\n"
@"      </project>\n"
@"    </event>\n"
@"  </library>\n"
@"</fcpxml>\n";

@interface FxGripFCPXMLDocumentTests : XCTestCase
@property (nonatomic, strong) NSURL *sandboxURL;
@end

@implementation FxGripFCPXMLDocumentTests

- (void)setUp
{
	[super setUp];
	self.sandboxURL = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
					   URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
	[NSFileManager.defaultManager createDirectoryAtURL:self.sandboxURL withIntermediateDirectories:YES attributes:nil error:NULL];
}

- (void)tearDown
{
	[NSFileManager.defaultManager removeItemAtURL:self.sandboxURL error:NULL];
	[super tearDown];
}

- (FxGripFCPXMLDocument *)sampleDocument
{
	NSError *error = nil;
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] initWithXMLString:kFxGripFCPXMLSampleProject error:&error];
	XCTAssertNotNil(document, @"%@", error);
	return document;
}

#pragma mark - Parsing

- (void)testParsesTheSampleProject
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	XCTAssertEqual(document.version.minor, 14);
	XCTAssertEqualObjects(document.importOptions, @{@"copy assets": @"0"});
	XCTAssertTrue(document.hasResources);
	XCTAssertEqual(document.resources.formats.count, (NSUInteger)1);
	XCTAssertEqual(document.resources.assets.count, (NSUInteger)1);
	XCTAssertEqual(document.resources.effects.count, (NSUInteger)2);
	XCTAssertEqualObjects([document.resources effectWithFxPlugUUID:@"11111111-2222-3333-4444-555555555555"].identifier, @"r3");
	XCTAssertEqualObjects(document.library.location, @"file:///Users/me/Movies/Lib.fcpbundle/");
	XCTAssertEqual(document.events.count, (NSUInteger)1);
	XCTAssertEqual(document.projects.count, (NSUInteger)1);
	XCTAssertEqualObjects(document.events.firstObject.eventName, @"Day 1");
	FxGripFCPXMLProject *project = document.projects.firstObject;
	XCTAssertEqualObjects(project.projectName, @"Cut");
	FxGripFCPXMLStoryElement *sequence = project.sequence;
	XCTAssertEqualObjects(sequence.kind, @"sequence");
	XCTAssertEqual(CMTimeCompare(sequence.duration, CMTimeMake(600600, 30000)), 0);
	FxGripFCPXMLStoryElement *clip = sequence.spine.storyChildren.firstObject;
	XCTAssertEqualObjects(clip.kind, @"asset-clip");
	XCTAssertEqualObjects(clip.referenceIdentifier, @"r2");
	XCTAssertEqualObjects([document resourceReferencedByElement:clip].resourceName, @"Clip");
	XCTAssertEqual(clip.anchoredItems.count, (NSUInteger)1);
	XCTAssertEqual(clip.markers.count, (NSUInteger)2);
	XCTAssertTrue(clip.markers.firstObject.isToDo);
	XCTAssertNotNil([clip adjustmentNamed:@"adjust-transform"]);
	FxGripFCPXMLFilter *filter = clip.videoFilters.firstObject;
	XCTAssertEqualObjects(filter.nameOverride, @"Soft Glow");
	XCTAssertEqualObjects(filter.effect.fxPlugUUID, @"11111111-2222-3333-4444-555555555555");
	XCTAssertEqual(filter.params.count, (NSUInteger)5);
	FxGripFCPXMLParam *amount = [filter paramWithKey:@"1"];
	XCTAssertTrue(amount.isAnimated);
	XCTAssertEqualObjects(amount.keyframeAnimation.keyframes.lastObject.interpolation, @"easeIn");
	XCTAssertEqualObjects([amount valueAtTime:CMTimeMake(15015, 30000)], @"0.5");
	XCTAssertEqualObjects([document elementWithIdentifier:@"ts1"].name, @"text-style-def");
	XCTAssertNil([document elementWithIdentifier:@"nope"]);
	XCTAssertEqual([document elementsNamed:@"param"].count, (NSUInteger)5);
	XCTAssertEqualObjects(document.validationProblems, @[]);
	XCTAssertEqual(document.minimumVersion.minor, 12, @"nameOverride arrived in 1.12");
}

- (void)testRejectsNonFCPXML
{
	NSError *error = nil;
	XCTAssertNil([[FxGripFCPXMLDocument alloc] initWithXMLString:@"<plist/>" error:&error]);
	XCTAssertEqual(error.code, kFxGripError_FCPXML);
	XCTAssertTrue([error.localizedDescription containsString:@"'plist'"]);
	error = nil;
	XCTAssertNil([[FxGripFCPXMLDocument alloc] initWithXMLString:@"not xml" error:&error]);
	XCTAssertNotNil(error);
	XCTAssertNil([[FxGripFCPXMLDocument alloc] initWithData:(id _Nonnull)nil error:&error]);
	XCTAssertEqual(error.code, kFxGripError_FCPXML);
	XCTAssertNil([[FxGripFCPXMLDocument alloc] initWithContentsOfURL:[self.sandboxURL URLByAppendingPathComponent:@"missing.fcpxml"] error:&error]);
	XCTAssertNotNil(error);
}

- (void)testAbsentVersionReadsAsLatest
{
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] initWithXMLString:@"<fcpxml/>" error:NULL];
	XCTAssertTrue(FxGripFCPXMLVersionEqual(document.version, FxGripFCPXMLVersionLatest()));
	document.version = FxGripFCPXMLVersionMake(1, 9);
	XCTAssertEqualObjects([document.rootElement stringForAttribute:@"version"], @"1.9");
	XCTAssertFalse(document.hasResources);
	XCTAssertEqual(document.topLevelItems.count, (NSUInteger)0);
	XCTAssertNil(document.library);
}

#pragma mark - Round trips

- (void)testWritesWithDeclarationAndDoctypeAndRoundTrips
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	NSString *xml = document.XMLString;
	XCTAssertTrue([xml hasPrefix:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE fcpxml>\n<fcpxml version=\"1.14\">"]);
	FxGripFCPXMLDocument *again = [[FxGripFCPXMLDocument alloc] initWithData:document.XMLData error:NULL];
	XCTAssertEqualObjects(again.XMLString, xml);
	XCTAssertEqual(again.projects.count, (NSUInteger)1);
	XCTAssertTrue([xml containsString:@"nameOverride=\"Soft Glow\""]);
	XCTAssertTrue([xml containsString:@"<option key=\"copy assets\" value=\"0\"/>"]);
}

- (void)testWritesAndReadsFileAndBundle
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	NSURL *fileURL = [self.sandboxURL URLByAppendingPathComponent:@"Cut.fcpxml"];
	NSError *error = nil;
	XCTAssertTrue([document writeToURL:fileURL error:&error], @"%@", error);
	FxGripFCPXMLDocument *fromFile = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:fileURL error:&error];
	XCTAssertNotNil(fromFile, @"%@", error);
	XCTAssertNil(fromFile.bundleURL);

	NSURL *bundleURL = [self.sandboxURL URLByAppendingPathComponent:@"Cut.fcpxmld"];
	XCTAssertTrue([document writeToURL:bundleURL error:&error], @"%@", error);
	XCTAssertEqualObjects(document.bundleURL, bundleURL);
	BOOL isDirectory = NO;
	XCTAssertTrue([NSFileManager.defaultManager fileExistsAtPath:bundleURL.path isDirectory:&isDirectory] && isDirectory);
	XCTAssertTrue([NSFileManager.defaultManager fileExistsAtPath:[bundleURL URLByAppendingPathComponent:FxGripFCPXMLBundleInfoFileName].path]);
	FxGripFCPXMLDocument *fromBundle = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:bundleURL error:&error];
	XCTAssertNotNil(fromBundle, @"%@", error);
	XCTAssertEqualObjects(fromBundle.bundleURL, bundleURL);
	XCTAssertEqualObjects(fromBundle.XMLString, document.XMLString);
	XCTAssertEqualObjects(fromBundle.rootElement.document.bundleURL, bundleURL, @"the bundle is reachable from any element");
}

- (void)testCopyIsIndependent
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	FxGripFCPXMLDocument *copy = [document copy];
	copy.version = FxGripFCPXMLVersionMake(1, 10);
	[copy.resources addResource:[FxGripFCPXMLEffect effectWithFxPlugUUID:@"X" name:@"X"]];
	XCTAssertEqual(document.version.minor, 14);
	XCTAssertEqual(document.resources.effects.count, (NSUInteger)2);
	XCTAssertEqual(copy.resources.effects.count, (NSUInteger)3);
}

#pragma mark - Building

- (void)testBuildsADocumentInDTDOrder
{
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	XCTAssertTrue(FxGripFCPXMLVersionEqual(document.version, FxGripFCPXMLVersionLatest()));
	XCTAssertTrue(document.hasResources);
	FxGripFCPXMLFormat *format = [FxGripFCPXMLFormat formatWithFrameDuration:CMTimeMake(100, 2400) width:1920 height:1080];
	[document.resources addResource:format];
	FxGripFCPXMLAsset *asset = [FxGripFCPXMLAsset assetWithName:@"Clip" fileURL:[NSURL fileURLWithPath:@"/tmp/Clip.mov"]];
	asset.formatIdentifier = format.identifier;
	asset.hasVideo = YES;
	asset.duration = CMTimeMake(10, 1);
	[document.resources addResource:asset];
	FxGripFCPXMLEffect *effect = [document.resources effectForFxPlugUUID:@"UUID-1" name:@"Grip"];
	FxGripFCPXMLStoryElement *sequence = [FxGripFCPXMLStoryElement sequenceWithFormatIdentifier:format.identifier duration:CMTimeMake(10, 1)];
	FxGripFCPXMLStoryElement *clip = [FxGripFCPXMLStoryElement assetClipWithAssetIdentifier:asset.identifier name:@"Clip" duration:CMTimeMake(10, 1)];
	FxGripFCPXMLFilter *filter = [FxGripFCPXMLFilter videoFilterWithEffectIdentifier:effect.identifier name:@"Grip"];
	[filter setValue:@"0.5" forParamNamed:@"Amount" key:@"1"];
	[clip addVideoFilter:filter];
	[sequence.spine addStoryElement:clip];
	FxGripFCPXMLProject *project = [FxGripFCPXMLProject projectWithName:@"Build" sequence:sequence];
	FxGripFCPXMLEvent *event = [document.libraryCreatingIfNeeded firstEventCreatingIfNeeded];
	event.eventName = @"Built";
	[event addItem:project];
	document.importOptions = @{@"copy assets": @"1", @"suppress warnings": @"1"};

	NSArray<NSString *> *rootChildren = [document.rootElement.children valueForKey:@"name"];
	XCTAssertEqualObjects(rootChildren, (@[@"import-options", @"resources", @"library"]));
	XCTAssertEqualObjects(document.validationProblems, @[]);
	XCTAssertEqual(document.minimumVersion.minor, 9, @"media-rep arrived in 1.9");
	XCTAssertEqualObjects(document.importOptions[@"suppress warnings"], @"1");
	document.importOptions = @{};
	XCTAssertEqual(document.importOptions.count, (NSUInteger)0);
	XCTAssertEqualObjects([document.rootElement.children valueForKey:@"name"], (@[@"resources", @"library"]));
	XCTAssertEqualObjects(filter.effect, effect);
	XCTAssertEqualObjects(document.library.events.firstObject, event);
	XCTAssertTrue([document.description containsString:FxGripFCPXMLVersionString(FxGripFCPXMLVersionLatest())]);
}

- (void)testTopLevelEventsWithoutLibrary
{
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	[document addTopLevelItem:[FxGripFCPXMLEvent eventWithName:@"Loose"]];
	XCTAssertNil(document.library);
	XCTAssertEqual(document.events.count, (NSUInteger)1);
	XCTAssertEqual(document.topLevelItems.count, (NSUInteger)1);
	XCTAssertEqualObjects(document.validationProblems, @[]);
}

#pragma mark - Validation

- (void)testValidationReportsDanglingReferencesAndDuplicateIdentifiers
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	FxGripFCPXMLStoryElement *clip = document.projects.firstObject.sequence.spine.storyChildren.firstObject;
	clip.videoFilters.firstObject.effectIdentifier = @"r99";
	FxGripFCPXMLEffect *duplicate = [FxGripFCPXMLEffect effectWithFxPlugUUID:@"D" name:@"D"];
	duplicate.identifier = @"r1";
	[document.resources addResource:duplicate];
	NSArray<NSString *> *problems = document.validationProblems;
	XCTAssertEqual(problems.count, (NSUInteger)2, @"%@", problems);
	XCTAssertTrue([problems[0] containsString:@"'r1' is declared twice"]);
	XCTAssertTrue([problems[1] containsString:@"'ref' refers to 'r99'"]);
}

- (void)testValidationReportsVersionMismatch
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	document.version = FxGripFCPXMLVersionMake(1, 8);
	NSArray<NSString *> *problems = document.validationProblems;
	XCTAssertTrue(problems.count >= 2, @"%@", problems);
	BOOL mentionsMediaRep = NO;
	BOOL mentionsNameOverride = NO;
	for (NSString *problem in problems) {
		mentionsMediaRep |= [problem containsString:@"'media-rep' is not in FCPXML 1.8"];
		mentionsNameOverride |= [problem containsString:@"'nameOverride' is not in FCPXML 1.8"];
	}
	XCTAssertTrue(mentionsMediaRep);
	XCTAssertTrue(mentionsNameOverride);
}

// NSXMLDTD reads its bytes as a C string. AddressSanitizer fails this test when the bytes are not terminated.
- (void)testDTDValidationReadsOnlyTheFile
{
	NSURL *url = [self temporaryDTDWithContents:@"<!ELEMENT fcpxml (resources?)>\n"
												@"<!ATTLIST fcpxml version CDATA #REQUIRED>\n"
												@"<!ELEMENT resources EMPTY>\n"];
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	NSError *error = nil;
	XCTAssertTrue([document validateAgainstDTDAtURL:url error:&error], @"%@", error);

	[document.rootElement addChild:[FxGripFCPXMLElement elementNamed:@"gizmo"]];
	XCTAssertFalse([document validateAgainstDTDAtURL:url error:&error]);
	XCTAssertNotNil(error);
}

- (void)testDTDValidationFailsWithoutAReadableDTD
{
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	NSError *error = nil;
	XCTAssertFalse([document validateAgainstDTDAtURL:[self temporaryDTDWithContents:@""] error:&error]);
	XCTAssertNotNil(error);

	error = nil;
	NSURL *missing = [self.sandboxURL URLByAppendingPathComponent:@"Missing.dtd"];
	XCTAssertFalse([document validateAgainstDTDAtURL:missing error:&error]);
	XCTAssertNotNil(error);
}

- (NSURL *)temporaryDTDWithContents:(NSString *)contents
{
	NSURL *url = [self.sandboxURL URLByAppendingPathComponent:@"Test.dtd"];
	NSError *error = nil;
	XCTAssertTrue([contents writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error], @"%@", error);
	return url;
}

- (void)testDTDValidationAgainstInstalledFinalCutPro
{
	FxGripFCPXMLDocument *document = self.sampleDocument;
	NSURL *dtd = [FxGripFinalCutPro installedDTDURLForVersion:document.version];
	if (dtd == nil) {
		NSError *error = nil;
		XCTAssertFalse([document validateAgainstDTDAtURL:nil error:&error]);
		XCTAssertEqual(error.code, kFxGripError_FCPXML);
		return;
	}
	NSError *error = nil;
	XCTAssertTrue([document validateAgainstDTDAtURL:nil error:&error], @"%@", error);
	XCTAssertTrue([document validateAgainstDTDAtURL:dtd error:&error], @"%@", error);
	XCTAssertEqualObjects(document.XMLString, self.sampleDocument.XMLString, @"validation leaves the document unchanged");

	FxGripFCPXMLDocument *broken = [document copy];
	[broken.rootElement addChild:[FxGripFCPXMLElement elementNamed:@"gizmo"]];
	XCTAssertFalse([broken validateAgainstDTDAtURL:nil error:&error]);
	XCTAssertNotNil(error);

	FxGripFCPXMLDocument *built = [[FxGripFCPXMLDocument alloc] init];
	FxGripFCPXMLEffect *effect = [built.resources effectForFxPlugUUID:@"UUID-1" name:@"Grip"];
	FxGripFCPXMLStoryElement *clip = [FxGripFCPXMLStoryElement clipWithName:@"Grip" duration:CMTimeMake(1, 1)];
	FxGripFCPXMLFilter *filter = [FxGripFCPXMLFilter videoFilterWithEffectIdentifier:effect.identifier name:@"Grip"];
	[filter setValue:@"0.5" forParamNamed:@"Amount" key:@"1"];
	[clip addVideoFilter:filter];
	[[built.libraryCreatingIfNeeded firstEventCreatingIfNeeded] addItem:clip];
	XCTAssertTrue([built validateAgainstDTDAtURL:nil error:&error], @"a filter-only clip is DTD-valid: %@", error);
	XCTAssertEqualObjects(built.validationProblems, @[]);
}

#pragma mark - Final Cut Pro's template forms

/*! The document Final Cut Pro 13.0.1 exported for an FxGrip effect under a Motion template, with
	a neutral home folder. */
- (FxGripFCPXMLDocument *)exportedTemplateDocument
{
	NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"TemplateExport" withExtension:@"fcpxml"];
	XCTAssertNotNil(url);
	NSError *error = nil;
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:url error:&error];
	XCTAssertNotNil(document, @"%@", error);
	return document;
}

/*! @abstract A key names a parameter ID as a whole number or as the last component of a template key path. */
- (void)testParamKeyForms
{
	XCTAssertEqualObjects(FxGripFCPXMLParamTemplateKeyRoot, @"9999");
	XCTAssertEqualObjects([FxGripFCPXMLParam parameterIDForKey:@"3"], @3);
	XCTAssertEqualObjects([FxGripFCPXMLParam parameterIDForKey:@"9999/10003/10007/3/1504710273/3"], @3);
	XCTAssertEqualObjects([FxGripFCPXMLParam parameterIDForKey:@"9999/10003/10007/3/1504710273/9995"], @9995);
	XCTAssertEqualObjects([FxGripFCPXMLParam templateKeyPrefixForKey:@"9999/10003/10007/3/1504710273/3"], @"9999/10003/10007/3/1504710273");
	XCTAssertEqualObjects([FxGripFCPXMLParam templateKeyPrefixForKey:@"9999/7"], @"9999");
	XCTAssertEqualObjects([FxGripFCPXMLParam parameterIDForKey:@"9999"], @9999, @"a lone number is a parameter ID");
	XCTAssertNil([FxGripFCPXMLParam templateKeyPrefixForKey:@"9999"]);
	for (NSString *key in @[@"", @"abc", @"-4", @"1.5", @"9998/10003/3", @"9999/abc/3", @"9999//3", @"9999/10003/", @"/9999/3", @"amount/3"]) {
		XCTAssertNil([FxGripFCPXMLParam parameterIDForKey:key], @"%@", key);
		XCTAssertNil([FxGripFCPXMLParam templateKeyPrefixForKey:key], @"%@", key);
	}
	XCTAssertNil([FxGripFCPXMLParam parameterIDForKey:nil]);
	XCTAssertNil([FxGripFCPXMLParam templateKeyPrefixForKey:nil]);
	XCTAssertEqualObjects([FxGripFCPXMLParam keyWithTemplateKeyPrefix:@"9999/10003/10007/3/1504710273" parameterID:3], @"9999/10003/10007/3/1504710273/3");
	XCTAssertEqualObjects([FxGripFCPXMLParam keyWithTemplateKeyPrefix:@"" parameterID:3], @"3");

	FxGripFCPXMLParam *param = [FxGripFCPXMLParam paramWithName:@"Mix" key:@"9999/10003/10007/3/1504710273/3" value:@"1"];
	XCTAssertEqualObjects(param.keyParameterID, @3);
	XCTAssertEqualObjects(param.templateKeyPrefix, @"9999/10003/10007/3/1504710273");
	param.key = @"3";
	XCTAssertEqualObjects(param.keyParameterID, @3);
	XCTAssertNil(param.templateKeyPrefix);
	param.key = nil;
	XCTAssertNil(param.keyParameterID);
}

/*! @abstract An effect uid that is a Motion template's path gives up its kind folder, category, and name. */
- (void)testEffectTemplateUIDParts
{
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLEffect *wrapped = (FxGripFCPXMLEffect *)[document.resources resourceWithIdentifier:@"r3"];
	XCTAssertTrue(wrapped.isMotionTemplate);
	XCTAssertTrue(wrapped.isUserTemplate);
	XCTAssertFalse(wrapped.isFxPlug);
	XCTAssertNil(wrapped.fxPlugUUID);
	XCTAssertEqualObjects(wrapped.templateKindFolder, @"Effects.localized");
	XCTAssertEqualObjects(wrapped.templateCategory, @"WorkflowProbe");
	XCTAssertEqualObjects(wrapped.templateName, @"WorkflowProbe Tint");
	XCTAssertEqualObjects(wrapped.templatePathComponents, (@[@"Effects.localized", @"WorkflowProbe", @"WorkflowProbe Tint", @"WorkflowProbe Tint.moef"]));
	XCTAssertTrue([wrapped.source hasPrefix:@"file:///Users/example/Library/Containers/com.apple.FinalCut/"]);

	FxGripFCPXMLEffect *builtIn = (FxGripFCPXMLEffect *)[document.resources resourceWithIdentifier:@"r2"];
	XCTAssertTrue(builtIn.isMotionTemplate);
	XCTAssertFalse(builtIn.isUserTemplate, @"a template Final Cut Pro ships starts with three dots");
	XCTAssertTrue([builtIn.uid hasPrefix:FxGripFCPXMLEffectBuiltInTemplateUIDPrefix]);
	XCTAssertEqualObjects(builtIn.templateKindFolder, @"Generators.localized");
	XCTAssertEqualObjects(builtIn.templateCategory, @"Solids", @"the category drops the .localized suffix");
	XCTAssertEqualObjects(builtIn.templateName, @"Custom");

	FxGripFCPXMLEffect *title = [FxGripFCPXMLEffect effectWithTemplateUID:@"~/Titles.localized/Bumper:Opener.localized/Basic Title.localized/Basic Title.moti" name:nil];
	XCTAssertEqualObjects(title.resourceName, @"Basic Title", @"a nil name takes the template's name");
	XCTAssertEqualObjects(title.templateCategory, @"Bumper:Opener");
	FxGripFCPXMLEffect *bare = [FxGripFCPXMLEffect effectWithTemplateUID:@"~/Effects.localized/Glow.moef" name:@"Shine"];
	XCTAssertEqualObjects(bare.resourceName, @"Shine");
	XCTAssertEqualObjects(bare.templateKindFolder, @"Effects.localized");
	XCTAssertNil(bare.templateCategory, @"a template directly in its kind folder has no category");
	XCTAssertEqualObjects(bare.templateName, @"Glow");

	FxGripFCPXMLEffect *plugIn = [FxGripFCPXMLEffect effectWithFxPlugUUID:@"11111111-2222-3333-4444-555555555555" name:@"Grip Glow"];
	XCTAssertFalse(plugIn.isMotionTemplate);
	XCTAssertFalse(plugIn.isUserTemplate);
	XCTAssertNil(plugIn.templatePathComponents);
	XCTAssertNil(plugIn.templateKindFolder);
	XCTAssertNil(plugIn.templateCategory);
	XCTAssertNil(plugIn.templateName);
	XCTAssertTrue([FxGripFCPXMLEffect isTemplateUID:@".../Transitions.localized/Dissolves.localized/Fade.localized/Fade.MOTR"]);
	for (NSString *uid in @[@"", @"Glow.moef", @"~/Effects.localized/Glow.txt", @"~/Effects.localized//Glow.moef", @"FxPlug:AAAA/Glow.moef", @"~/Effects.localized/Glow"]) {
		XCTAssertFalse([FxGripFCPXMLEffect isTemplateUID:uid], @"%@", uid);
	}
	XCTAssertFalse([FxGripFCPXMLEffect isTemplateUID:nil]);

	FxGripFCPXMLDocument *fresh = [[FxGripFCPXMLDocument alloc] init];
	FxGripFCPXMLResources *resources = fresh.resources;
	FxGripFCPXMLEffect *added = [resources effectForTemplateUID:wrapped.uid name:nil];
	XCTAssertEqualObjects(added.resourceName, @"WorkflowProbe Tint");
	XCTAssertEqualObjects(added.identifier, @"r1");
	XCTAssertEqualObjects([resources effectForTemplateUID:wrapped.uid name:@"Other"].identifier, @"r1", @"the effect is added once");
	XCTAssertEqual(resources.effects.count, (NSUInteger)1);
}

/*! @abstract A template reference comes from its parts, from the plugin property, or from an exported filter, and writes keys and the effect resource. */
- (void)testTemplateReference
{
	NSString *uid = @"~/Effects.localized/WorkflowProbe/WorkflowProbe Tint/WorkflowProbe Tint.moef";
	NSString *prefix = @"9999/10003/10007/3/1504710273";
	FxGripFCPXMLTemplateReference *reference = [FxGripFCPXMLTemplateReference referenceWithUID:uid name:nil source:nil keyPrefix:prefix];
	XCTAssertEqualObjects(reference.uid, uid);
	XCTAssertEqualObjects(reference.keyPrefix, prefix);
	XCTAssertNil(reference.name);
	XCTAssertNil(reference.source);
	XCTAssertEqualObjects([reference keyForParameterID:3], @"9999/10003/10007/3/1504710273/3");
	XCTAssertEqualObjects([reference parameterIDForKey:@"9999/10003/10007/3/1504710273/3"], @3);
	XCTAssertEqualObjects([reference parameterIDForKey:@"3"], @3);
	XCTAssertNil([reference parameterIDForKey:@"9999/10003/10007/3/77/3"], @"another node of the template");
	XCTAssertNil([reference parameterIDForKey:@"Mix"]);
	XCTAssertTrue([reference.description containsString:prefix]);
	XCTAssertEqual([reference copy], reference, @"a reference is immutable");

	XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithUID:@"FxPlug:AAAA" name:nil source:nil keyPrefix:nil]);
	for (NSString *malformed in @[@"", @"10003/10007", @"9999/abc", @"9999/10003/"]) {
		XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithUID:uid name:nil source:nil keyPrefix:malformed], @"%@", malformed);
	}
	FxGripFCPXMLTemplateReference *loose = [FxGripFCPXMLTemplateReference referenceWithUID:uid name:@"" source:@"" keyPrefix:nil];
	XCTAssertNil(loose.name);
	XCTAssertNil(loose.source);
	XCTAssertEqualObjects([loose keyForParameterID:3], @"3", @"no prefix, no path");
	XCTAssertEqualObjects([loose parameterIDForKey:@"9999/1/2/3"], @3, @"a reference without a prefix accepts any");
	XCTAssertNotEqualObjects(loose, reference);
	XCTAssertEqualObjects(loose, [FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:uid]);
	XCTAssertNotEqualObjects(loose, uid);

	// The plugin property: one entry or an array, each a uid string or a dictionary.
	NSDictionary *entry = @{kFxGripTemplateProperty_UID: uid, kFxGripTemplateProperty_KeyPrefix: prefix, kFxGripTemplateProperty_Name: @"Tint"};
	FxGripFCPXMLTemplateReference *declared = [FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:entry];
	XCTAssertEqualObjects(declared.keyPrefix, prefix);
	XCTAssertEqualObjects(declared.name, @"Tint");
	XCTAssertEqual(declared.hash, [FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:entry].hash);
	for (id malformed in @[@{}, @{kFxGripTemplateProperty_UID: @7}, @{kFxGripTemplateProperty_UID: uid, kFxGripTemplateProperty_KeyPrefix: @9999},
						   @{kFxGripTemplateProperty_UID: uid, kFxGripTemplateProperty_Name: @1}, @{kFxGripTemplateProperty_UID: @"Glow.moef"}, @42, @"FxPlug:AAAA"]) {
		XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:malformed], @"%@", malformed);
	}
	XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:nil]);
	XCTAssertEqualObjects([FxGripFCPXMLTemplateReference referencesWithPropertyList:nil], @[]);
	XCTAssertEqualObjects([FxGripFCPXMLTemplateReference referencesWithPropertyList:uid], @[loose]);
	XCTAssertEqualObjects([FxGripFCPXMLTemplateReference referencesWithPropertyList:entry], @[declared]);
	XCTAssertEqualObjects([FxGripFCPXMLTemplateReference referencesWithPropertyList:(@[entry, @42, uid])], (@[declared, loose]));
	NSDictionary *plugIn = @{kProPlugPlugIn_UuidProperty: @"U", kProPlugPlugIn_ClassNameProperty: @"C", kProPlugPlugIn_GroupUUIDProperty: @"G",
							 kProPlugPlugInX_TemplatesProperty: uid};
	XCTAssertEqualObjects(plugIn.pluginTemplates, @[uid], @"a single entry is wrapped in an array");
	NSMutableDictionary *other = [plugIn mutableCopy];
	other[kProPlugPlugInX_TemplatesProperty] = @[entry, uid];
	XCTAssertEqualObjects(other.pluginTemplates, (@[entry, uid]));
	other[kProPlugPlugInX_TemplatesProperty] = @7;
	XCTAssertNil(other.pluginTemplates);
	XCTAssertNil(@{kProPlugPlugInX_TemplatesProperty: uid}.pluginTemplates, @"only a plug-in's dictionary answers");

	// From the filter Final Cut Pro exported.
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *exported = [document elementsNamed:@"filter-video"].firstObject;
	XCTAssertEqualObjects(exported.templateKeyPrefix, prefix);
	FxGripFCPXMLTemplateReference *fromExport = [FxGripFCPXMLTemplateReference referenceWithFilter:exported];
	XCTAssertEqualObjects(fromExport.uid, uid);
	XCTAssertEqualObjects(fromExport.name, @"WorkflowProbe Tint");
	XCTAssertEqualObjects(fromExport.keyPrefix, prefix);
	XCTAssertTrue([fromExport.source hasSuffix:@"WorkflowProbe%20Tint.moef"]);
	FxGripFCPXMLTemplateReference *completed = [loose referenceCompletedFromFilter:exported];
	XCTAssertEqualObjects(completed, fromExport, @"the export supplies what the declaration lacks");
	XCTAssertEqualObjects([declared referenceCompletedFromFilter:exported].name, @"Tint", @"the declaration's own parts stay");
	FxGripFCPXMLTemplateReference *elsewhere = [FxGripFCPXMLTemplateReference referenceWithUID:@"~/Effects.localized/Glow.moef" name:nil source:nil keyPrefix:nil];
	XCTAssertEqual([elsewhere referenceCompletedFromFilter:exported], elsewhere, @"another template's filter completes nothing");

	// A second node's param under another prefix leaves the filter without a shared prefix.
	[exported addParam:[FxGripFCPXMLParam paramWithName:@"Amount" key:@"9999/10003/10007/3/77/1" value:@"0"]];
	XCTAssertNil(exported.templateKeyPrefix);
	XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithFilter:exported].keyPrefix);
	FxGripFCPXMLFilter *detached = [FxGripFCPXMLFilter videoFilterWithEffectIdentifier:nil name:@"Loose"];
	XCTAssertNil([FxGripFCPXMLTemplateReference referenceWithFilter:detached], @"no effect resource, no template");
	XCTAssertNil(detached.templateKeyPrefix);

	// The custom values Final Cut Pro exported come along, by parameter ID.
	XCTAssertEqualObjects([fromExport.exportedCustomValues.allKeys sortedArrayUsingSelector:@selector(compare:)], (@[@100, @9995]));
	XCTAssertEqualObjects(fromExport.exportedCustomValues[@100].parameterName, @"Workflow");
	XCTAssertEqual(fromExport.exportedCustomValues[@9995].channelFlags, 12889161760ULL);
	XCTAssertEqual(completed.exportedCustomValues.count, (NSUInteger)2);
	XCTAssertEqual(loose.exportedCustomValues.count, (NSUInteger)0, @"a declaration carries none");
	XCTAssertEqual(declared.exportedCustomValues.count, (NSUInteger)0);
	XCTAssertEqual([declared referenceCompletedFromFilter:exported].exportedCustomValues.count, (NSUInteger)2);
	XCTAssertEqualObjects([reference referenceCompletedFromFilter:exported].keyPrefix, prefix);

	FxGripFCPXMLDocument *fresh = [[FxGripFCPXMLDocument alloc] init];
	FxGripFCPXMLResources *resources = fresh.resources;
	FxGripFCPXMLEffect *effect = [fromExport effectInResources:resources];
	XCTAssertEqualObjects(effect.uid, uid);
	XCTAssertEqualObjects(effect.resourceName, @"WorkflowProbe Tint");
	XCTAssertEqualObjects(effect.source, fromExport.source);
	XCTAssertEqualObjects([declared effectInResources:resources].identifier, effect.identifier);
	FxGripFCPXMLDocument *another = [[FxGripFCPXMLDocument alloc] init];
	XCTAssertEqualObjects([reference effectInResources:another.resources].resourceName, @"WorkflowProbe Tint", @"a reference without a name takes the template's");
}

/*! @abstract A custom value in Motion's own encoding is recognized. */
- (void)testMotionEncodedCustomValues
{
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *exported = [document elementsNamed:@"filter-video"].firstObject;
	FxGripFCPXMLParam *custom = [exported paramNamed:@"Workflow"];
	XCTAssertTrue([FxGripFCPXMLValue isMotionEncodedString:custom.value]);
	XCTAssertTrue([FxGripFCPXMLValue isMotionEncodedString:[exported paramNamed:@"Plugin Data"].value]);
	NSString *spaced = [NSString stringWithFormat:@"%@\n %@", [custom.value substringToIndex:10], [custom.value substringFromIndex:10]];
	XCTAssertTrue([FxGripFCPXMLValue isMotionEncodedString:spaced]);
	NSString *otherXML = [[@"<?xml version=\"1.0\"?>\n<plist version=\"1.0\"><dict/></plist>" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
	for (NSString *plain in @[@"", @"0.5", @"0 0.537099 1", @"Hello", @"PD94bWwg", otherXML, [FxGripFCPXMLValue archiveStringForObject:@{@"a": @1}]]) {
		XCTAssertFalse([FxGripFCPXMLValue isMotionEncodedString:plain], @"%@", plain);
		XCTAssertNil([FxGripFCPXMLMotionValue motionValueWithString:plain], @"%@", plain);
	}
	XCTAssertFalse([FxGripFCPXMLValue isMotionEncodedString:nil]);
	XCTAssertNil([FxGripFCPXMLMotionValue motionValueWithString:nil]);
}

/*! @abstract Motion's text encoding of data: a length, a marker byte, the data, and padding, six bits a character. */
- (void)testMotionDataEncoding
{
	NSData *three = [@"abc" dataUsingEncoding:NSASCIIStringEncoding];
	XCTAssertEqualObjects([FxGripFCPXMLValue motionStringForData:three], @"**********AeMK7X");
	XCTAssertEqualObjects([FxGripFCPXMLValue motionStringForData:NSData.data], @"***********e");
	const uint8_t high = 0xFF;
	XCTAssertEqualObjects([FxGripFCPXMLValue motionStringForData:[NSData dataWithBytes:&high length:1]], @"**********2ezk**", @"zero bytes fill up to three");
	XCTAssertNil([FxGripFCPXMLValue motionStringForData:nil]);

	XCTAssertEqualObjects([FxGripFCPXMLValue dataForMotionString:@"**********AeMK7X"], three);
	XCTAssertEqualObjects([FxGripFCPXMLValue dataForMotionString:@"****** ****\n\tAeMK 7X\r\n"], three, @"whitespace is skipped");
	XCTAssertEqualObjects([FxGripFCPXMLValue dataForMotionString:@"***********e"], NSData.data);
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:@"**********AfMK7X"], @"another byte where the marker belongs");
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:@"**********Ae"], @"shorter than the stated length");
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:@"**********AeMK7="], @"a character outside the alphabet");
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:@"********"], @"shorter than the header");
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:@""]);
	XCTAssertNil([FxGripFCPXMLValue dataForMotionString:nil]);

	// Every length and every byte value survives the round trip.
	NSMutableData *bytes = [NSMutableData data];
	for (NSUInteger length = 0; length < 300; length++) {
		NSString *encoded = [FxGripFCPXMLValue motionStringForData:bytes];
		XCTAssertEqual(encoded.length % 4, (NSUInteger)0);
		XCTAssertEqual(encoded.length, (9 + length + 2) / 3 * 4);
		XCTAssertEqualObjects([FxGripFCPXMLValue dataForMotionString:encoded], bytes, @"%lu", (unsigned long)length);
		uint8_t next = (uint8_t)(length * 7 + 3);
		[bytes appendBytes:&next length:1];
	}
}

/*! @abstract The custom values of the recorded export read to their parts, and the parts write the same text. */
- (void)testMotionValueReadsAndRewritesTheExportedFragment
{
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *exported = [document elementsNamed:@"filter-video"].firstObject;
	FxGripFCPXMLParam *workflow = [exported paramNamed:@"Workflow"];
	FxGripFCPXMLMotionValue *value = [FxGripFCPXMLMotionValue motionValueWithString:workflow.value];
	XCTAssertEqualObjects(value.parameterName, @"Workflow");
	XCTAssertEqual(value.parameterID, (NSUInteger)100);
	XCTAssertEqual(value.channelFlags, 12884901904ULL);
	XCTAssertEqual(value.channelFlags, FxGripFCPXMLMotionDefaultChannelFlags);
	XCTAssertEqualObjects(value.documentVersion, @"5.15");
	XCTAssertEqualObjects(value.documentVersion, FxGripFCPXMLMotionDocumentVersion);
	XCTAssertEqual(value.keypointCount, (NSUInteger)0);
	XCTAssertEqual(value.data.length, (NSUInteger)566);
	XCTAssertEqual(value.defaultData.length, (NSUInteger)630);
	XCTAssertEqualObjects(value.string, workflow.value, @"the parts write Final Cut Pro's text byte for byte");
	XCTAssertTrue([value.description containsString:@"Workflow"]);

	FxGripFCPXMLParam *pluginDataParam = [exported paramNamed:@"Plugin Data"];
	FxGripFCPXMLMotionValue *pluginData = [FxGripFCPXMLMotionValue motionValueWithString:pluginDataParam.value];
	XCTAssertEqual(pluginData.parameterID, (NSUInteger)9995);
	XCTAssertEqual(pluginData.channelFlags, 12889161760ULL);
	XCTAssertEqual(pluginData.data.length, (NSUInteger)1105);
	XCTAssertEqual(pluginData.defaultData.length, (NSUInteger)460);
	XCTAssertEqualObjects(pluginData.string, pluginDataParam.value);

	// The value is the plug-in's own class, which the caller allows.
	NSSet<Class> *classes = [NSSet setWithObject:FxGripDictionary.class];
	FxGripDictionary *status = [value objectWithClasses:classes];
	XCTAssertTrue([status isKindOfClass:FxGripDictionary.class]);
	XCTAssertEqualObjects(status.data, @{});
	FxGripDictionary *defaultStatus = [value defaultObjectWithClasses:classes];
	XCTAssertTrue([defaultStatus isKindOfClass:FxGripDictionary.class]);
	XCTAssertEqualObjects(defaultStatus.data, (@{@"intValue": @0, @"stringValue": @"starting"}));
	XCTAssertEqual(workflow.valueForm, FxGripFCPXMLValueFormFinalCutPro);
	id read = [FxGripPreset valueFromParam:workflow type:FxParameterType_Custom form:workflow.valueForm archiveClasses:classes];
	XCTAssertEqualObjects(read, status);
	// FxGrip's instance data is a class of its own, outside the property-list classes.
	XCTAssertNil([pluginData objectWithClasses:nil]);
	XCTAssertNil([FxGripPreset valueFromParam:pluginDataParam archiveClasses:nil]);
	XCTAssertNil([pluginData objectWithClasses:classes]);

	// A value of property-list classes archives to the bytes Final Cut Pro stored.
	id emptyDefault = [pluginData defaultObjectWithClasses:nil];
	XCTAssertEqualObjects(emptyDefault, @{});
	XCTAssertEqualObjects([FxGripFCPXMLValue customDataForObject:emptyDefault], pluginData.defaultData);
	XCTAssertEqualObjects([FxGripFCPXMLValue objectForCustomData:[FxGripFCPXMLValue customDataForObject:defaultStatus] classes:classes], defaultStatus);

	// A copy is independent.
	FxGripFCPXMLMotionValue *copy = [value copy];
	copy.parameterName = @"Other";
	copy.channelFlags = 1;
	XCTAssertEqualObjects(value.parameterName, @"Workflow");
	XCTAssertEqual(value.channelFlags, 12884901904ULL);
	XCTAssertEqualObjects(copy.data, value.data);
	XCTAssertEqualObjects(copy.defaultData, value.defaultData);
	XCTAssertEqualObjects(copy.documentVersion, @"5.15");
}

/*! @abstract A new custom value writes the recorded shape and reads back. */
- (void)testMotionValueWritesANewValue
{
	FxGripFCPXMLMotionValue *fresh = [FxGripFCPXMLMotionValue motionValueWithParameterName:@"A \"quoted\" <name> & more" parameterID:7];
	XCTAssertNil(fresh.string, @"no data, no string");
	XCTAssertNil([fresh objectWithClasses:nil]);
	XCTAssertFalse([fresh setObject:nil]);
	XCTAssertFalse([fresh setObject:(id)[[NSObject alloc] init]], @"an object that cannot be archived");
	XCTAssertNil(fresh.data);
	XCTAssertTrue([fresh setObject:@{@"a": @1}]);
	NSString *string = fresh.string;
	XCTAssertTrue([FxGripFCPXMLValue isMotionEncodedString:string]);
	NSString *text = [[NSString alloc] initWithData:[[NSData alloc] initWithBase64EncodedString:string options:0] encoding:NSUTF8StringEncoding];
	XCTAssertTrue([text hasPrefix:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE ozxmlscene>\n<ozml version=\"5.15\">\n\n<factory id=\"1\" uuid=\"6f69a722e95c4b7a870bfb0345c9f167\">\n"]);
	XCTAssertTrue([text containsString:@"<parameter name=\"A &quot;quoted&quot; &lt;name&gt; &amp; more\" id=\"7\" flags=\"12884901904\">\n\t<flags>12884901904</flags>\n\t<numberOfKeypoints>0</numberOfKeypoints>\n\t<defaultVal>"]);
	XCTAssertTrue([text hasSuffix:@"</dataValue>\n</parameter>\n\n</ozml>\n"]);

	FxGripFCPXMLMotionValue *reread = [FxGripFCPXMLMotionValue motionValueWithString:string];
	XCTAssertEqualObjects(reread.parameterName, fresh.parameterName);
	XCTAssertEqual(reread.parameterID, (NSUInteger)7);
	XCTAssertEqual(reread.channelFlags, FxGripFCPXMLMotionDefaultChannelFlags);
	XCTAssertEqualObjects([reread objectWithClasses:nil], @{@"a": @1});
	XCTAssertEqualObjects(reread.defaultData, reread.data, @"without a default of its own the value stands in");
	XCTAssertTrue([fresh setDefaultObject:@{@"a": @0}]);
	XCTAssertFalse([fresh setDefaultObject:nil]);
	fresh.channelFlags = 12889161760ULL;
	reread = [FxGripFCPXMLMotionValue motionValueWithString:fresh.string];
	XCTAssertEqualObjects([reread defaultObjectWithClasses:nil], @{@"a": @0});
	XCTAssertEqualObjects([reread objectWithClasses:nil], @{@"a": @1});
	XCTAssertEqual(reread.channelFlags, 12889161760ULL);

	// The archive layer on its own.
	NSData *customData = [FxGripFCPXMLValue customDataForObject:@[@"x", @2]];
	XCTAssertEqualObjects([FxGripFCPXMLValue objectForCustomData:customData classes:nil], (@[@"x", @2]));
	XCTAssertNil([FxGripFCPXMLValue objectForCustomData:customData classes:[NSSet setWithObject:NSString.class]], @"a class outside the allowed ones");
	XCTAssertNil([FxGripFCPXMLValue objectForCustomData:[@"not an archive" dataUsingEncoding:NSUTF8StringEncoding] classes:nil]);
	XCTAssertNil([FxGripFCPXMLValue objectForCustomData:[NSKeyedArchiver archivedDataWithRootObject:@{@"a": @1} requiringSecureCoding:YES error:NULL] classes:nil],
				 @"a keyed archive without the host's entries");
	XCTAssertNil([FxGripFCPXMLValue objectForCustomData:nil classes:nil]);
	XCTAssertNil([FxGripFCPXMLValue customDataForObject:nil]);

	// A fragment needs a parameter element with an id.
	NSString *(^fragment)(NSString *) = ^NSString *(NSString *body) {
		NSString *document = [NSString stringWithFormat:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE ozxmlscene>\n<ozml version=\"5.16\">\n%@</ozml>\n", body];
		return [[document dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
	};
	XCTAssertNil([FxGripFCPXMLMotionValue motionValueWithString:fragment(@"")]);
	XCTAssertNil([FxGripFCPXMLMotionValue motionValueWithString:fragment(@"<parameter name=\"X\"></parameter>\n")]);
	FxGripFCPXMLMotionValue *bare = [FxGripFCPXMLMotionValue motionValueWithString:fragment(@"<parameter name=\"X\" id=\"3\">\n\t<flags>16</flags>\n\t<numberOfKeypoints>2</numberOfKeypoints>\n</parameter>\n")];
	XCTAssertEqual(bare.parameterID, (NSUInteger)3);
	XCTAssertEqual(bare.channelFlags, 16ULL, @"the flags element stands in for the attribute");
	XCTAssertEqual(bare.keypointCount, (NSUInteger)2);
	XCTAssertEqualObjects(bare.documentVersion, @"5.16");
	XCTAssertNil(bare.data);
	XCTAssertNil(bare.string);
	XCTAssertNil([bare objectWithClasses:nil]);
}

/*! @abstract A color in Final Cut Pro's form is three sRGB-encoded components. */
- (void)testFinalCutProColorEncoding
{
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue sRGBEncodedValueForLinearValue:0.25], 0.537099, 5e-7, @"the value Final Cut Pro exported for 0.25");
	XCTAssertEqual([FxGripFCPXMLValue sRGBEncodedValueForLinearValue:0], 0.0);
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue sRGBEncodedValueForLinearValue:1], 1, 1e-12);
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue sRGBEncodedValueForLinearValue:0.002], 0.02584, 1e-12, @"the linear segment near black");
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue sRGBEncodedValueForLinearValue:-0.25], -0.537099, 5e-7, @"mirrored below zero");
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue linearValueForSRGBEncodedValue:0.537099], 0.25, 1e-6);
	XCTAssertEqual([FxGripFCPXMLValue linearValueForSRGBEncodedValue:0], 0.0);
	XCTAssertEqualWithAccuracy([FxGripFCPXMLValue linearValueForSRGBEncodedValue:1], 1, 1e-12);
	for (NSNumber *linear in @[@-0.5, @0, @0.001, @0.0031308, @0.18, @0.25, @1, @2.5]) {
		double encoded = [FxGripFCPXMLValue sRGBEncodedValueForLinearValue:linear.doubleValue];
		XCTAssertEqualWithAccuracy([FxGripFCPXMLValue linearValueForSRGBEncodedValue:encoded], linear.doubleValue, 1e-12, @"%@", linear);
	}

	// Writing: three components, no alpha.
	NSDictionary *color = @{kFxParameterProperty_Red: @0, kFxParameterProperty_Green: @0.25, kFxParameterProperty_Blue: @1, kFxParameterProperty_Alpha: @0.5};
	NSString *written = [FxGripFCPXMLValue stringForValue:color type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFinalCutPro];
	NSArray<NSNumber *> *components = [FxGripFCPXMLValue numbersForString:written];
	XCTAssertEqual(components.count, (NSUInteger)3, @"the form carries no alpha");
	XCTAssertEqualObjects(components[0], @0);
	XCTAssertEqualWithAccuracy(components[1].doubleValue, 0.537099, 5e-7);
	XCTAssertEqualObjects(components[2], @1);
	XCTAssertEqualObjects([FxGripFCPXMLValue stringForValue:color type:FxParameterType_None form:FxGripFCPXMLValueFormFinalCutPro], written);
	XCTAssertEqualObjects([FxGripFCPXMLValue stringForValue:color type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro], written);
	XCTAssertEqualObjects([FxGripFCPXMLValue stringForValue:color type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFxGrip], @"0 0.25 1 0.5",
						  @"FxGrip's form keeps the components as held, with alpha");
	XCTAssertNil([FxGripFCPXMLValue stringForValue:@"red" type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertNil([FxGripFCPXMLValue stringForValue:nil type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertNil([FxGripFCPXMLValue stringForValue:@{@"a": @1} type:FxParameterType_Custom form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertEqualObjects([FxGripFCPXMLValue stringForValue:@0.5 type:FxParameterType_Float form:FxGripFCPXMLValueFormFinalCutPro], @"0.5");
	XCTAssertEqualObjects([FxGripFCPXMLValue stringForValue:@YES type:FxParameterType_Toggle form:FxGripFCPXMLValueFormFinalCutPro], @"1");

	// Reading: linear components, and no alpha entry, so an RGBA parameter keeps its own.
	NSDictionary *read = [FxGripFCPXMLValue valueForString:@"0 0.537099 1" type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFinalCutPro];
	XCTAssertEqualObjects(read[kFxParameterProperty_Red], @0);
	XCTAssertEqualWithAccuracy([read[kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	XCTAssertEqualWithAccuracy([read[kFxParameterProperty_Blue] doubleValue], 1, 1e-12);
	XCTAssertNil(read[kFxParameterProperty_Alpha]);
	NSDictionary *withAlpha = [FxGripFCPXMLValue valueForString:@"0 0.537099 1 0.5" type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFinalCutPro];
	XCTAssertEqualObjects(withAlpha[kFxParameterProperty_Alpha], @0.5, @"a fourth component reads as the alpha, as written");
	XCTAssertEqualWithAccuracy([withAlpha[kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	NSDictionary *inferred = [FxGripFCPXMLValue valueForString:@"0 0.537099 1" type:FxParameterType_None form:FxGripFCPXMLValueFormFinalCutPro];
	XCTAssertEqualWithAccuracy([inferred[kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	NSDictionary *held = [FxGripFCPXMLValue valueForString:@"0 0.537099 1" type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFxGrip];
	XCTAssertEqualObjects(held[kFxParameterProperty_Green], @0.537099);
	XCTAssertEqualObjects(held[kFxParameterProperty_Alpha], @1);
	XCTAssertNil([FxGripFCPXMLValue valueForString:@"0 1" type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertNil([FxGripFCPXMLValue valueForString:@"" type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertNil([FxGripFCPXMLValue valueForString:nil type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro]);
	XCTAssertEqualObjects([FxGripFCPXMLValue valueForString:@"0.75" type:FxParameterType_None form:FxGripFCPXMLValueFormFinalCutPro], @0.75);
	XCTAssertEqualObjects([FxGripFCPXMLValue valueForString:@"1 2" type:FxParameterType_Point form:FxGripFCPXMLValueFormFinalCutPro][kFxParameterProperty_Y], @2);
	XCTAssertEqualObjects([FxGripFCPXMLValue valueForString:@"Hello" type:FxParameterType_String form:FxGripFCPXMLValueFormFinalCutPro], @"Hello");

	// A round trip through the form returns the value the plug-in holds.
	NSDictionary *back = [FxGripFCPXMLValue valueForString:written type:FxParameterType_RGB form:FxGripFCPXMLValueFormFinalCutPro];
	XCTAssertEqualWithAccuracy([back[kFxParameterProperty_Green] doubleValue], 0.25, 1e-12);
}

/*! @abstract A param's value form follows the document: its key, then the effect it sits under. */
- (void)testParamValueForm
{
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *exported = [document elementsNamed:@"filter-video"].firstObject;
	FxGripFCPXMLParam *tint = [exported paramNamed:@"Tint"];
	XCTAssertEqual(tint.valueForm, FxGripFCPXMLValueFormFinalCutPro);
	NSDictionary *color = [FxGripPreset valueFromParam:tint archiveClasses:nil];
	XCTAssertEqualWithAccuracy([color[kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	XCTAssertNil(color[kFxParameterProperty_Alpha]);
	NSDictionary *held = [FxGripPreset valueFromParam:tint type:FxParameterType_RGBA form:FxGripFCPXMLValueFormFxGrip archiveClasses:nil];
	XCTAssertEqualObjects(held[kFxParameterProperty_Green], @0.537099);
	XCTAssertEqualObjects([FxGripPreset valueFromParam:[exported paramNamed:@"Amount"] archiveClasses:nil], @1);

	// A key in another form takes the form of the effect the param sits under.
	FxGripFCPXMLParam *named = [FxGripFCPXMLParam paramWithName:@"Extra" key:nil value:@"0 0.537099 1"];
	XCTAssertEqual(named.valueForm, FxGripFCPXMLValueFormFxGrip, @"a param outside a document");
	[exported addParam:named];
	XCTAssertEqual(named.valueForm, FxGripFCPXMLValueFormFinalCutPro);
	FxGripFCPXMLParam *nested = [FxGripFCPXMLParam paramWithName:@"Inner" key:@"4" value:@"1"];
	[named addSubparam:nested];
	XCTAssertEqual(nested.valueForm, FxGripFCPXMLValueFormFinalCutPro);

	// A document Final Cut Pro wrote carries template effects, which have no FxPlug UUID.
	NSString *plugInUUID = @"11111111-2222-3333-4444-555555555555";
	XCTAssertNil([document.resources effectWithFxPlugUUID:plugInUUID]);
	FxGripFCPXMLEffect *own = [document.resources effectForFxPlugUUID:plugInUUID name:@"Grip"];
	XCTAssertFalse(own.isMotionTemplate);
	XCTAssertEqualObjects(own.fxPlugUUID, plugInUUID);
	XCTAssertEqual(document.resources.effects.count, (NSUInteger)3);
	XCTAssertEqualObjects([document.resources effectForFxPlugUUID:plugInUUID name:@"Grip"].identifier, own.identifier);
	exported.effectIdentifier = own.identifier;
	XCTAssertEqual(named.valueForm, FxGripFCPXMLValueFormFxGrip);
	XCTAssertEqual(nested.valueForm, FxGripFCPXMLValueFormFxGrip);
	XCTAssertEqual(tint.valueForm, FxGripFCPXMLValueFormFinalCutPro, @"a template key path decides by itself");
	exported.effectIdentifier = @"r99";
	XCTAssertEqual(named.valueForm, FxGripFCPXMLValueFormFxGrip, @"a reference that resolves to nothing");

	FxGripFCPXMLParam *path = [FxGripFCPXMLParam paramWithName:@"Mix" key:@"9999/1/2/3" value:@"1"];
	XCTAssertEqual(path.valueForm, FxGripFCPXMLValueFormFinalCutPro);
	XCTAssertEqual([FxGripFCPXMLParam paramWithName:@"Mix" key:@"3" value:@"1"].valueForm, FxGripFCPXMLValueFormFxGrip);

	// A custom parameter: Final Cut Pro's form holds a Motion fragment and nothing else.
	XCTAssertNil([FxGripPreset valueFromParam:[FxGripFCPXMLParam paramWithName:@"C" key:@"9999/1/7" value:@"plain"]
										 type:FxParameterType_Custom form:FxGripFCPXMLValueFormFinalCutPro archiveClasses:nil]);
	XCTAssertEqualObjects([FxGripPreset valueFromParam:[FxGripFCPXMLParam paramWithName:@"C" key:@"7" value:@"plain"]
												   type:FxParameterType_Custom form:FxGripFCPXMLValueFormFxGrip archiveClasses:nil], @"plain");
}

@end
