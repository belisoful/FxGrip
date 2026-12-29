/*!
	@file       FxGripPresetMediaTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripPresetMediaTests
	@abstract   Tests the preset model's category, thumbnail, and preview movie.
	@discussion Introduced in FxGrip 0.1.0. The tests cover the file-form round trip of the three media keys and the lookup of a thumbnail and a preview in a media folder built in a temporary directory.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripPreset.h>

@interface FxGripPresetMediaTests : XCTestCase
@property (nonatomic, strong) NSURL *folderURL;
@end

@implementation FxGripPresetMediaTests

- (void)setUp
{
	[super setUp];
	// The lookup resolves symbolic links, and the temporary directory sits behind one.
	NSURL *folder = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
	self.folderURL = folder.URLByResolvingSymlinksInPath;
}

- (void)tearDown
{
	[NSFileManager.defaultManager removeItemAtURL:self.folderURL error:NULL];
	[super tearDown];
}

#pragma mark Fixtures

- (NSURL *)writeFileAtPath:(NSString *)path
{
	NSURL *url = [self.folderURL URLByAppendingPathComponent:path];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
										 withIntermediateDirectories:YES attributes:nil error:NULL]);
	XCTAssertTrue([NSData.data writeToURL:url atomically:YES]);
	return url;
}

/*! A preset saved to the media folder and read back, so it carries a file URL. */
- (FxGripPreset *)savedPresetNamed:(NSString *)name configure:(void (^ _Nullable)(FxGripPreset *preset))configure
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.name = name;
	if (configure != nil) {
		configure(preset);
	}
	NSURL *url = [self.folderURL URLByAppendingPathComponent:[name stringByAppendingPathExtension:kFxPreset_Extension]];
	XCTAssertTrue([preset savePresetToURL:url]);
	return [FxGripPreset loadPresetFromURL:url];
}

#pragma mark File form

/*! @abstract The category and the two media paths round-trip through the file form under their FxGrip keys. */
- (void)testTheMediaKeysRoundTripThroughTheFileForm
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.category = @"Warm";
	preset.thumbnailPath = @"thumbs/glow.png";
	preset.previewPath = @"movies/glow.mov";

	NSDictionary *dictionary = preset.presetDictionary;
	XCTAssertEqualObjects(dictionary[kFxGripPresetKey_Category], @"Warm");
	XCTAssertEqualObjects(dictionary[kFxGripPresetKey_Thumbnail], @"thumbs/glow.png");
	XCTAssertEqualObjects(dictionary[kFxGripPresetKey_Preview], @"movies/glow.mov");

	FxGripPreset *copy = [[FxGripPreset alloc] initWithPresetDictionary:dictionary];
	XCTAssertEqualObjects(copy.category, @"Warm");
	XCTAssertEqualObjects(copy.thumbnailPath, @"thumbs/glow.png");
	XCTAssertEqualObjects(copy.previewPath, @"movies/glow.mov");
}

/*! @abstract A preset without media writes none of the three keys, and a mistyped value is dropped on read. */
- (void)testAbsentAndMistypedMediaKeysAreDropped
{
	NSDictionary *dictionary = [[FxGripPreset alloc] init].presetDictionary;
	XCTAssertNil(dictionary[kFxGripPresetKey_Category]);
	XCTAssertNil(dictionary[kFxGripPresetKey_Thumbnail]);
	XCTAssertNil(dictionary[kFxGripPresetKey_Preview]);

	FxGripPreset *preset = [[FxGripPreset alloc] initWithPresetDictionary:@{kFxGripPresetKey_Category: @1,
																			kFxGripPresetKey_Thumbnail: @[@"a.png"],
																			kFxGripPresetKey_Preview: @{}}];
	XCTAssertNil(preset.category);
	XCTAssertNil(preset.thumbnailPath);
	XCTAssertNil(preset.previewPath);
}

/*! @abstract The file form carries neither the file URL nor the media folder. */
- (void)testTheFileFormOmitsTheFileLocation
{
	FxGripPreset *preset = [self savedPresetNamed:@"Glow" configure:nil];
	preset.mediaDirectoryURL = self.folderURL;
	for (id value in preset.presetDictionary.allValues) {
		XCTAssertFalse([value isKindOfClass:NSURL.class]);
	}
}

#pragma mark Media folder

/*! @abstract A loaded preset records its file, and its media folder defaults to the file's folder. */
- (void)testALoadedPresetRecordsItsFileAndMediaFolder
{
	FxGripPreset *preset = [self savedPresetNamed:@"Glow" configure:nil];
	XCTAssertEqualObjects(preset.fileURL.lastPathComponent, @"Glow.fxpreset");
	XCTAssertEqualObjects(preset.mediaDirectoryURL.URLByStandardizingPath.path, self.folderURL.path);

	NSURL *elsewhere = [self.folderURL URLByAppendingPathComponent:@"media" isDirectory:YES];
	preset.mediaDirectoryURL = elsewhere;
	XCTAssertEqualObjects(preset.mediaDirectoryURL, elsewhere, @"an assigned media folder wins");
}

/*! @abstract A preset built in memory has no media folder and so no media. */
- (void)testAPresetWithoutAMediaFolderHasNoMedia
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.name = @"Glow";
	preset.thumbnailPath = @"Glow.png";
	XCTAssertNil(preset.fileURL);
	XCTAssertNil(preset.mediaDirectoryURL);
	XCTAssertNil(preset.thumbnailURL);
	XCTAssertNil(preset.previewURL);
}

/*! @abstract Resources without folders still have the pictures, found by their file names after the media folder. */
- (void)testMediaIsFoundInFlatResources
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.name = @"Glow";
	preset.thumbnailPath = @"thumbs/Look.png";
	preset.flatMediaDirectoryURL = self.folderURL;
	XCTAssertNil(preset.thumbnailURL);
	NSURL *flat = [self.folderURL URLByAppendingPathComponent:@"Look.png"];
	XCTAssertTrue([NSData.data writeToURL:flat atomically:YES]);
	XCTAssertEqualObjects(preset.thumbnailURL.lastPathComponent, @"Look.png");

	NSURL *media = [self.folderURL URLByAppendingPathComponent:@"media" isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:[media URLByAppendingPathComponent:@"thumbs"] withIntermediateDirectories:YES attributes:nil error:NULL]);
	XCTAssertTrue([NSData.data writeToURL:[media URLByAppendingPathComponent:@"thumbs/Look.png"] atomically:YES]);
	preset.mediaDirectoryURL = media;
	XCTAssertTrue([preset.thumbnailURL.path hasSuffix:@"media/thumbs/Look.png"], @"the media folder comes first");
}

#pragma mark Lookup

/*! @abstract A file beside the preset with its base name and a media extension is found. */
- (void)testSidecarMediaIsFoundByTheFileBaseName
{
	FxGripPreset *preset = [self savedPresetNamed:@"Glow" configure:^(FxGripPreset *configured) {
		configured.name = @"A Different Display Name";
	}];
	XCTAssertNil(preset.thumbnailURL);
	XCTAssertNil(preset.previewURL);

	NSURL *thumbnail = [self writeFileAtPath:@"Glow.jpg"];
	NSURL *preview = [self writeFileAtPath:@"Glow.mp4"];
	XCTAssertEqualObjects(preset.thumbnailURL.path, thumbnail.path);
	XCTAssertEqualObjects(preset.previewURL.path, preview.path);
}

/*! @abstract The extensions are tried in their listed order. */
- (void)testSidecarExtensionsAreTriedInOrder
{
	XCTAssertEqualObjects(FxGripPreset.thumbnailFileExtensions.firstObject, @"png");
	XCTAssertEqualObjects(FxGripPreset.previewFileExtensions.firstObject, @"mov");

	FxGripPreset *preset = [self savedPresetNamed:@"Glow" configure:nil];
	[self writeFileAtPath:@"Glow.tiff"];
	NSURL *png = [self writeFileAtPath:@"Glow.png"];
	[self writeFileAtPath:@"Glow.m4v"];
	NSURL *mov = [self writeFileAtPath:@"Glow.mov"];
	XCTAssertEqualObjects(preset.thumbnailURL.path, png.path);
	XCTAssertEqualObjects(preset.previewURL.path, mov.path);
}

/*! @abstract An explicit path that names an existing file wins over a sidecar, and a missing one falls back to the sidecar. */
- (void)testAnExplicitPathWinsWhenItsFileExists
{
	FxGripPreset *preset = [self savedPresetNamed:@"Glow" configure:^(FxGripPreset *configured) {
		configured.thumbnailPath = @"thumbs/custom.png";
		configured.previewPath = @"movies/custom.mov";
	}];
	NSURL *sidecarThumbnail = [self writeFileAtPath:@"Glow.png"];
	NSURL *sidecarPreview = [self writeFileAtPath:@"Glow.mov"];
	XCTAssertEqualObjects(preset.thumbnailURL.path, sidecarThumbnail.path, @"the explicit file is missing");
	XCTAssertEqualObjects(preset.previewURL.path, sidecarPreview.path);

	NSURL *thumbnail = [self writeFileAtPath:@"thumbs/custom.png"];
	NSURL *preview = [self writeFileAtPath:@"movies/custom.mov"];
	XCTAssertEqualObjects(preset.thumbnailURL.path, thumbnail.path);
	XCTAssertEqualObjects(preset.previewURL.path, preview.path);
}

/*! @abstract A preset with no file finds its sidecar media by its display name in the assigned media folder. */
- (void)testAPresetWithoutAFileUsesItsNameForSidecarMedia
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.mediaDirectoryURL = self.folderURL;
	XCTAssertNil(preset.thumbnailURL, @"a preset with neither a file nor a name has no sidecar name");

	preset.name = @"Table Preset";
	NSURL *thumbnail = [self writeFileAtPath:@"Table Preset.png"];
	XCTAssertEqualObjects(preset.thumbnailURL.path, thumbnail.path);
}

/*! @abstract A path that leaves the media folder is ignored, and so is a path that names a folder. */
- (void)testAPathOutsideTheMediaFolderIsIgnored
{
	NSURL *media = [self.folderURL URLByAppendingPathComponent:@"media" isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:media withIntermediateDirectories:YES attributes:nil error:NULL]);
	[self writeFileAtPath:@"outside.png"];
	[self writeFileAtPath:@"media/inside.png"];
	[self writeFileAtPath:@"media/folder.png/placeholder"];

	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.mediaDirectoryURL = media;

	preset.thumbnailPath = @"../outside.png";
	XCTAssertNil(preset.thumbnailURL);
	preset.thumbnailPath = [self.folderURL URLByAppendingPathComponent:@"outside.png"].path;
	XCTAssertNil(preset.thumbnailURL, @"an absolute path is taken as relative and names no file");
	preset.thumbnailPath = @"folder.png";
	XCTAssertNil(preset.thumbnailURL);
	preset.thumbnailPath = @"sub/../inside.png";
	XCTAssertEqualObjects(preset.thumbnailURL.lastPathComponent, @"inside.png");
}

/*! @abstract A symbolic link inside the media folder that points outside it is ignored. */
- (void)testASymbolicLinkOutOfTheMediaFolderIsIgnored
{
	NSURL *media = [self.folderURL URLByAppendingPathComponent:@"media" isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:media withIntermediateDirectories:YES attributes:nil error:NULL]);
	NSURL *outside = [self writeFileAtPath:@"outside.png"];
	XCTAssertTrue([NSFileManager.defaultManager createSymbolicLinkAtURL:[media URLByAppendingPathComponent:@"link.png"]
													 withDestinationURL:outside error:NULL]);

	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.mediaDirectoryURL = media;
	preset.thumbnailPath = @"link.png";
	XCTAssertNil(preset.thumbnailURL);
}

@end
