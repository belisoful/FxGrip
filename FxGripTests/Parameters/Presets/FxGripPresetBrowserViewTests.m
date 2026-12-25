/*!
	@file       FxGripPresetBrowserViewTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripPresetBrowserViewTests
	@abstract   Tests the preset browser's sections, collection, tiles, thumbnails, and previews.
	@discussion Introduced in FxGrip 0.1.0. The tests build presets with media in a temporary folder. A thumbnail is a PNG drawn in memory, and a preview is a three-frame movie written with AVAssetWriter; a test that needs the movie skips when the writer cannot produce it.
*/

#import <XCTest/XCTest.h>
#import <AVFoundation/AVFoundation.h>
#import <FxGrip/FxGripPresetBrowserView.h>

// Implemented in FxGripPresetBrowserView.m and absent from the public header.
@interface FxGripPresetTileView : NSView
@property (strong, nullable, nonatomic) FxGripPreset *preset;
@property (assign, nonatomic, getter=isSelected) BOOL selected;
@property (readonly, nonatomic) NSImageView *imageView;
@property (readonly, nonatomic) NSTextField *nameField;
@property (readonly, nonatomic, getter=isPreviewing) BOOL previewing;
+ (NSImage *)placeholderImage;
- (void)startPreview;
- (void)stopPreview;
- (void)showImage:(nullable NSImage *)image forPreset:(FxGripPreset *)preset;
@end

@interface FxGripPresetBrowserItem : NSCollectionViewItem
@property (readonly, nonatomic) FxGripPresetTileView *tileView;
@end

@interface FxGripPresetBrowserHeaderView : NSView
@property (readonly, nonatomic) NSTextField *titleField;
@end

@interface FxGripPresetBrowserView (FxGripPresetBrowserViewTests) <NSCollectionViewDataSource, NSCollectionViewDelegate>
@property (strong, nonatomic) NSSearchField *searchField;
@property (strong, nonatomic) NSCollectionView *collectionView;
- (void)searchFieldChanged:(NSSearchField *)sender;
@end


@interface FxGripPresetBrowserViewTests : XCTestCase
@property (nonatomic, strong) NSURL *folderURL;
@property (nonatomic, strong) NSMutableArray<NSWindow *> *windows;
@end

@implementation FxGripPresetBrowserViewTests

- (void)setUp
{
	[super setUp];
	self.windows = NSMutableArray.new;
	NSURL *folder = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
	XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
	self.folderURL = folder.URLByResolvingSymlinksInPath;
}

- (void)tearDown
{
	for (NSWindow *window in self.windows) {
		window.contentView = nil;
		[window close];
	}
	self.windows = nil;
	[NSFileManager.defaultManager removeItemAtURL:self.folderURL error:NULL];
	[super tearDown];
}

#pragma mark Fixtures

- (FxGripPreset *)presetNamed:(nullable NSString *)name category:(nullable NSString *)category
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.name = name;
	preset.category = category;
	return preset;
}

/*! A preset whose media folder is the test folder, so files written there are its media. */
- (FxGripPreset *)mediaPresetNamed:(NSString *)name
{
	FxGripPreset *preset = [self presetNamed:name category:nil];
	preset.mediaDirectoryURL = self.folderURL;
	return preset;
}

- (NSArray<NSString *> *)titlesOf:(NSArray<FxGripPresetBrowserSection *> *)sections
{
	return [sections valueForKey:@"title"];
}

- (NSArray<NSString *> *)namesIn:(FxGripPresetBrowserSection *)section
{
	return [section.presets valueForKey:@"name"];
}

- (NSURL *)writeImageNamed:(NSString *)name width:(NSInteger)width height:(NSInteger)height
{
	NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
																 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
																colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	memset(rep.bitmapData, 0x80, (size_t)(rep.bytesPerRow * height));
	NSURL *url = [self.folderURL URLByAppendingPathComponent:name];
	XCTAssertTrue([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:url atomically:YES]);
	return url;
}

/*! Writes a three-frame Motion JPEG movie, or returns nil when the writer fails. */
- (nullable NSURL *)writeMovieNamed:(NSString *)name
{
	NSURL *url = [self.folderURL URLByAppendingPathComponent:name];
	AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:NULL];
	NSDictionary *settings = @{AVVideoCodecKey: AVVideoCodecTypeJPEG, AVVideoWidthKey: @64, AVVideoHeightKey: @36};
	AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
	NSDictionary *attributes = @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
								 (__bridge NSString *)kCVPixelBufferWidthKey: @64,
								 (__bridge NSString *)kCVPixelBufferHeightKey: @36};
	AVAssetWriterInputPixelBufferAdaptor *adaptor =
		[AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:attributes];
	if (writer == nil || ![writer canAddInput:input]) {
		return nil;
	}
	[writer addInput:input];
	if (![writer startWriting]) {
		return nil;
	}
	[writer startSessionAtSourceTime:kCMTimeZero];
	for (int frame = 0; frame < 3; frame++) {
		CVPixelBufferRef buffer = NULL;
		if (CVPixelBufferCreate(kCFAllocatorDefault, 64, 36, kCVPixelFormatType_32BGRA, NULL, &buffer) != kCVReturnSuccess) {
			return nil;
		}
		CVPixelBufferLockBaseAddress(buffer, 0);
		memset(CVPixelBufferGetBaseAddress(buffer), 0x60 + frame * 0x20, CVPixelBufferGetDataSize(buffer));
		CVPixelBufferUnlockBaseAddress(buffer, 0);
		NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
		while (!input.isReadyForMoreMediaData && deadline.timeIntervalSinceNow > 0) {
			[NSThread sleepForTimeInterval:0.005];
		}
		BOOL appended = input.isReadyForMoreMediaData && [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(frame, 10)];
		CVPixelBufferRelease(buffer);
		if (!appended) {
			return nil;
		}
	}
	[input markAsFinished];
	[writer endSessionAtSourceTime:CMTimeMake(3, 10)];
	dispatch_semaphore_t finished = dispatch_semaphore_create(0);
	[writer finishWritingWithCompletionHandler:^{
		dispatch_semaphore_signal(finished);
	}];
	dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
	return writer.status == AVAssetWriterStatusCompleted ? url : nil;
}

- (NSURL *)movieNamedOrSkip:(NSString *)name
{
	NSURL *url = [self writeMovieNamed:name];
	if (url == nil) {
		XCTSkip(@"AVAssetWriter cannot write the preview movie fixture here");
	}
	return url;
}

/*! Spins the main run loop until the condition holds, so main-queue deliveries can run. */
- (BOOL)waitFor:(BOOL (^)(void))condition
{
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while (!condition() && deadline.timeIntervalSinceNow > 0) {
		[NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
	}
	return condition();
}

- (FxGripPresetBrowserView *)browser
{
	return [[FxGripPresetBrowserView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
}

- (FxGripPresetTileView *)tile
{
	return [[FxGripPresetTileView alloc] initWithFrame:NSMakeRect(0, 0, 168, 120)];
}

- (nullable AVPlayerLayer *)previewLayerOf:(FxGripPresetTileView *)tile
{
	for (NSView *subview in tile.subviews) {
		if ([subview.layer isKindOfClass:AVPlayerLayer.class]) {
			return (AVPlayerLayer *)subview.layer;
		}
	}
	return nil;
}

- (NSWindow *)windowHosting:(NSView *)view
{
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
												   styleMask:NSWindowStyleMaskBorderless
													 backing:NSBackingStoreBuffered
													   defer:YES];
	window.releasedWhenClosed = NO;
	window.contentView = view;
	[self.windows addObject:window];
	return window;
}

#pragma mark Sections

/*! @abstract The user presets come first, then each plugin category in order of first appearance, with uncategorized plugin presets under the built-in title. */
- (void)testSectionsListUserPresetsThenPluginCategories
{
	NSArray *user = @[[self presetNamed:@"Mine" category:@"Ignored"], [self presetNamed:@"Also Mine" category:nil]];
	NSArray *plugin = @[[self presetNamed:@"Ember" category:@"Warm"],
						[self presetNamed:@"Plain" category:nil],
						[self presetNamed:@"Frost" category:@"Cool"],
						[self presetNamed:@"Sunset" category:@"Warm"],
						[self presetNamed:@"Blank" category:@""]];

	NSArray<FxGripPresetBrowserSection *> *sections =
		[FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:nil];

	XCTAssertEqualObjects([self titlesOf:sections], (@[kFxPresetBrowserSection_User, @"Warm", kFxPresetBrowserSection_BuiltIn, @"Cool"]));
	XCTAssertEqualObjects([self namesIn:sections[0]], (@[@"Mine", @"Also Mine"]));
	XCTAssertEqualObjects([self namesIn:sections[1]], (@[@"Ember", @"Sunset"]));
	XCTAssertEqualObjects([self namesIn:sections[2]], (@[@"Plain", @"Blank"]));
	XCTAssertEqualObjects([self namesIn:sections[3]], (@[@"Frost"]));
}

/*! @abstract A preset with no name is left out, and a section left empty is omitted. */
- (void)testSectionsOmitUnnamedPresetsAndEmptySections
{
	NSArray *user = @[[self presetNamed:nil category:nil], [self presetNamed:@"" category:nil]];
	NSArray *plugin = @[[self presetNamed:nil category:@"Warm"], [self presetNamed:@"Frost" category:@"Cool"]];

	NSArray<FxGripPresetBrowserSection *> *sections =
		[FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:nil];

	XCTAssertEqualObjects([self titlesOf:sections], (@[@"Cool"]));
	XCTAssertEqualObjects([FxGripPresetBrowserSection sectionsWithUserPresets:@[] pluginPresets:@[] searchText:nil], @[]);
}

/*! @abstract A search keeps presets whose name or category contains the text, ignoring case and diacritics; a blank search keeps every preset. */
- (void)testSearchTextFiltersByNameAndCategory
{
	NSArray *user = @[[self presetNamed:@"Café Glow" category:nil], [self presetNamed:@"Steel" category:nil]];
	NSArray *plugin = @[[self presetNamed:@"Ember" category:@"Warm Glows"], [self presetNamed:@"Frost" category:@"Cool"]];

	NSArray<FxGripPresetBrowserSection *> *sections =
		[FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:@"  GLOW "];
	XCTAssertEqualObjects([self titlesOf:sections], (@[kFxPresetBrowserSection_User, @"Warm Glows"]));
	XCTAssertEqualObjects([self namesIn:sections[0]], (@[@"Café Glow"]));
	XCTAssertEqualObjects([self namesIn:sections[1]], (@[@"Ember"]));

	sections = [FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:@"cafe"];
	XCTAssertEqualObjects([self titlesOf:sections], (@[kFxPresetBrowserSection_User]));

	sections = [FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:@"   "];
	XCTAssertEqual(sections.count, (NSUInteger)3);
	XCTAssertEqualObjects([FxGripPresetBrowserSection sectionsWithUserPresets:user pluginPresets:plugin searchText:@"zzz"], @[]);
}

#pragma mark Browser content

/*! @abstract The browser feeds its sections to the collection view, titles each header, and gives each item its preset. */
- (void)testTheBrowserFeedsItsSectionsToTheCollectionView
{
	FxGripPresetBrowserView *browser = [self browser];
	XCTAssertEqualObjects(browser.sections, @[]);
	XCTAssertEqual([browser numberOfSectionsInCollectionView:browser.collectionView], 0);

	[browser setUserPresets:@[[self presetNamed:@"Mine" category:nil]]
			  pluginPresets:@[[self presetNamed:@"Ember" category:@"Warm"], [self presetNamed:@"Sunset" category:@"Warm"]]];
	[self windowHosting:browser];
	[browser layoutSubtreeIfNeeded];

	XCTAssertEqual([browser numberOfSectionsInCollectionView:browser.collectionView], 2);
	XCTAssertEqual([browser collectionView:browser.collectionView numberOfItemsInSection:0], 1);
	XCTAssertEqual([browser collectionView:browser.collectionView numberOfItemsInSection:1], 2);

	NSIndexPath *sunset = [NSIndexPath indexPathForItem:1 inSection:1];
	FxGripPresetBrowserItem *item = (FxGripPresetBrowserItem *)[browser collectionView:browser.collectionView itemForRepresentedObjectAtIndexPath:sunset];
	XCTAssertTrue([item isKindOfClass:FxGripPresetBrowserItem.class]);
	XCTAssertEqualObjects(item.tileView.nameField.stringValue, @"Sunset");
	XCTAssertEqualObjects(item.tileView.accessibilityLabel, @"Sunset");

	FxGripPresetBrowserHeaderView *header = (FxGripPresetBrowserHeaderView *)
		[browser collectionView:browser.collectionView viewForSupplementaryElementOfKind:NSCollectionElementKindSectionHeader
					atIndexPath:[NSIndexPath indexPathForItem:0 inSection:1]];
	XCTAssertEqualObjects(header.titleField.stringValue, @"Warm");
	XCTAssertNoThrow([header cacheDisplayInRect:header.bounds toBitmapImageRep:[header bitmapImageRepForCachingDisplayInRect:header.bounds]]);
}

/*! @abstract Setting the search text filters the sections and fills the field, and typing in the field does the same. */
- (void)testTheSearchTextFiltersTheBrowser
{
	FxGripPresetBrowserView *browser = [self browser];
	[browser setUserPresets:@[[self presetNamed:@"Mine" category:nil]]
			  pluginPresets:@[[self presetNamed:@"Ember" category:@"Warm"]]];

	browser.searchText = @"ember";
	XCTAssertEqualObjects([self titlesOf:browser.sections], (@[@"Warm"]));
	XCTAssertEqualObjects(browser.searchField.stringValue, @"ember");

	browser.searchField.stringValue = @"mine";
	[browser searchFieldChanged:browser.searchField];
	XCTAssertEqualObjects(browser.searchText, @"mine");
	XCTAssertEqualObjects([self titlesOf:browser.sections], (@[kFxPresetBrowserSection_User]));

	browser.searchText = nil;
	XCTAssertEqualObjects(browser.searchField.stringValue, @"");
	XCTAssertEqual(browser.sections.count, (NSUInteger)2);
}

/*! @abstract The selected preset name selects its first tile, survives a reload, and an unknown or nil name clears the selection. */
- (void)testTheSelectedPresetNameSelectsItsTile
{
	FxGripPresetBrowserView *browser = [self browser];
	[browser setUserPresets:@[[self presetNamed:@"Ember" category:nil]]
			  pluginPresets:@[[self presetNamed:@"Frost" category:nil], [self presetNamed:@"Ember" category:nil]]];

	browser.selectedPresetName = @"Ember";
	XCTAssertEqualObjects(browser.collectionView.selectionIndexPaths, [NSSet setWithObject:[NSIndexPath indexPathForItem:0 inSection:0]]);

	[browser setUserPresets:@[] pluginPresets:@[[self presetNamed:@"Frost" category:nil], [self presetNamed:@"Ember" category:nil]]];
	XCTAssertEqualObjects(browser.collectionView.selectionIndexPaths, [NSSet setWithObject:[NSIndexPath indexPathForItem:1 inSection:0]]);

	browser.selectedPresetName = @"Missing";
	XCTAssertEqual(browser.collectionView.selectionIndexPaths.count, (NSUInteger)0);
	browser.selectedPresetName = nil;
	XCTAssertEqual(browser.collectionView.selectionIndexPaths.count, (NSUInteger)0);
}

/*! @abstract Selecting a tile reports its preset and records its name; an empty selection reports nothing. */
- (void)testSelectingATileReportsItsPreset
{
	FxGripPresetBrowserView *browser = [self browser];
	FxGripPreset *frost = [self presetNamed:@"Frost" category:nil];
	[browser setUserPresets:@[] pluginPresets:@[[self presetNamed:@"Ember" category:nil], frost]];
	NSMutableArray<FxGripPreset *> *reported = NSMutableArray.new;

	[browser collectionView:browser.collectionView didSelectItemsAtIndexPaths:[NSSet setWithObject:[NSIndexPath indexPathForItem:1 inSection:0]]];
	XCTAssertEqualObjects(browser.selectedPresetName, @"Frost", @"the name is recorded with no handler set");

	browser.presetHandler = ^(FxGripPreset *preset) {
		[reported addObject:preset];
	};
	[browser collectionView:browser.collectionView didSelectItemsAtIndexPaths:[NSSet set]];
	XCTAssertEqual(reported.count, (NSUInteger)0);
	[browser collectionView:browser.collectionView didSelectItemsAtIndexPaths:[NSSet setWithObject:[NSIndexPath indexPathForItem:1 inSection:0]]];
	XCTAssertEqualObjects(reported, (@[frost]));
}

/*! @abstract The close handler runs once when the browser leaves a window it was in, and never for a browser that was in none. */
- (void)testTheCloseHandlerRunsWhenTheBrowserLeavesItsWindow
{
	FxGripPresetBrowserView *browser = [self browser];
	__block NSUInteger closes = 0;
	NSView *container = [[NSView alloc] initWithFrame:browser.frame];
	[container addSubview:browser];
	[browser removeFromSuperview];
	browser.closeHandler = ^{
		closes += 1;
	};
	[container addSubview:browser];
	[browser removeFromSuperview];
	XCTAssertEqual(closes, (NSUInteger)0, @"the browser was never in a window");

	NSWindow *window = [self windowHosting:browser];
	XCTAssertEqual(closes, (NSUInteger)0);
	window.contentView = nil;
	XCTAssertEqual(closes, (NSUInteger)1);

	browser.closeHandler = nil;
	window.contentView = browser;
	XCTAssertNoThrow(window.contentView = nil);
	XCTAssertEqual(closes, (NSUInteger)1);
}

/*! @abstract A browser decoded from an archive is built like one made in code. */
- (void)testABrowserFromACoderIsBuilt
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)] encodeWithCoder:archiver];
	[archiver finishEncoding];
	NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:NULL];
	unarchiver.requiresSecureCoding = NO;

	FxGripPresetBrowserView *browser = [[FxGripPresetBrowserView alloc] initWithCoder:unarchiver];

	XCTAssertNotNil(browser.collectionView);
	XCTAssertEqualObjects(browser.sections, @[]);
}

#pragma mark Images

/*! @abstract A thumbnail is decoded at the requested size, and a file that is not an image yields nil. */
- (void)testThumbnailsAreDecodedAtTheRequestedSize
{
	NSURL *image = [self writeImageNamed:@"wide.png" width:640 height:360];
	NSImage *thumbnail = [FxGripPresetBrowserView thumbnailImageAtURL:image maxPixelSize:320];
	XCTAssertTrue(NSEqualSizes(thumbnail.size, NSMakeSize(320, 180)), @"%@", NSStringFromSize(thumbnail.size));

	NSURL *text = [self.folderURL URLByAppendingPathComponent:@"notes.png"];
	XCTAssertTrue([@"not an image" writeToURL:text atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
	XCTAssertNil([FxGripPresetBrowserView thumbnailImageAtURL:text maxPixelSize:320]);
	XCTAssertNil([FxGripPresetBrowserView thumbnailImageAtURL:[self.folderURL URLByAppendingPathComponent:@"missing.png"] maxPixelSize:320]);
}

- (nullable NSImage *)posterForMovieAtURL:(NSURL *)url
{
	XCTestExpectation *answered = [self expectationWithDescription:@"poster"];
	__block NSImage *poster = nil;
	[FxGripPresetBrowserView posterImageForMovieAtURL:url maxPixelSize:320 completion:^(NSImage *image) {
		poster = image;
		[answered fulfill];
	}];
	[self waitForExpectations:@[answered] timeout:20];
	return poster;
}

/*! @abstract A file that is not a movie yields no poster. */
- (void)testAFileThatIsNotAMovieHasNoPoster
{
	NSURL *text = [self.folderURL URLByAppendingPathComponent:@"notes.mov"];
	XCTAssertTrue([@"not a movie" writeToURL:text atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
	XCTAssertNil([self posterForMovieAtURL:text]);
}

/*! @abstract The poster of a movie is its first frame. */
- (void)testAMovieYieldsAPoster
{
	NSURL *movie = [self movieNamedOrSkip:@"clip.mov"];
	NSImage *poster = [self posterForMovieAtURL:movie];
	XCTAssertTrue(NSEqualSizes(poster.size, NSMakeSize(64, 36)), @"%@", NSStringFromSize(poster.size));
}

#pragma mark Tiles

/*! @abstract A tile shows the preset's name and a placeholder, then the thumbnail once it loads. */
- (void)testATileShowsItsNameAndThumbnail
{
	[self writeImageNamed:@"Ember.png" width:64 height:36];
	FxGripPresetTileView *tile = [self tile];

	tile.preset = [self mediaPresetNamed:@"Ember"];

	XCTAssertEqualObjects(tile.nameField.stringValue, @"Ember");
	XCTAssertEqualObjects(tile.toolTip, @"Ember");
	XCTAssertNotNil(tile.imageView.image, @"the placeholder shows until the thumbnail loads");
	XCTAssertTrue([self waitFor:^BOOL {
		return tile.imageView.image.size.width == 64;
	}]);

	tile.preset = nil;
	XCTAssertEqualObjects(tile.nameField.stringValue, @"");
	XCTAssertNil(tile.toolTip);
}

/*! @abstract A tile with no media keeps the placeholder, and an unreadable thumbnail leaves it in place. */
- (void)testATileWithoutReadableMediaKeepsThePlaceholder
{
	FxGripPresetTileView *tile = [self tile];
	tile.preset = [self mediaPresetNamed:@"Bare"];
	NSImage *placeholder = tile.imageView.image;
	XCTAssertNotNil(placeholder);

	XCTAssertTrue([@"not an image" writeToURL:[self.folderURL URLByAppendingPathComponent:@"Broken.png"] atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
	FxGripPreset *broken = [self mediaPresetNamed:@"Broken"];
	tile.preset = broken;
	[tile showImage:nil forPreset:broken];
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
	XCTAssertTrue(NSEqualSizes(tile.imageView.image.size, placeholder.size));
}

/*! @abstract An image that arrives after the tile moved to another preset is not shown. */
- (void)testALateImageForAnotherPresetIsNotShown
{
	FxGripPresetTileView *tile = [self tile];
	FxGripPreset *first = [self mediaPresetNamed:@"First"];
	tile.preset = first;
	tile.preset = [self mediaPresetNamed:@"Second"];
	NSImage *shown = tile.imageView.image;
	NSImage *late = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];

	[tile showImage:late forPreset:first];
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
	XCTAssertEqual(tile.imageView.image, shown);

	[tile showImage:late forPreset:tile.preset];
	XCTAssertTrue([self waitFor:^BOOL {
		return tile.imageView.image == late;
	}]);
}

/*! @abstract A tile with a preview movie and no thumbnail shows the movie's first frame. */
- (void)testATileWithOnlyAPreviewShowsItsPoster
{
	[self movieNamedOrSkip:@"Motion.mov"];
	FxGripPresetTileView *tile = [self tile];

	tile.preset = [self mediaPresetNamed:@"Motion"];

	XCTAssertTrue([self waitFor:^BOOL {
		return tile.imageView.image.size.width == 64;
	}]);
}

/*! @abstract The pointer entering a tile starts its looping preview over the thumbnail, and the pointer leaving stops it. */
- (void)testThePointerStartsAndStopsThePreview
{
	[self movieNamedOrSkip:@"Motion.mov"];
	FxGripPresetTileView *tile = [self tile];
	tile.preset = [self mediaPresetNamed:@"Motion"];
	NSUInteger subviews = tile.subviews.count;
	NSEvent *noEvent = nil;
	XCTAssertFalse(tile.isPreviewing);

	[tile mouseEntered:noEvent];
	XCTAssertTrue(tile.isPreviewing);
	XCTAssertEqual(tile.subviews.count, subviews + 1);
	AVPlayerLayer *layer = [self previewLayerOf:tile];
	XCTAssertNotNil(layer, @"the preview plays in a view above the thumbnail");
	XCTAssertTrue(layer.player.isMuted);

	[tile startPreview];
	XCTAssertEqual(tile.subviews.count, subviews + 1, @"a running preview is not started again");

	[tile mouseExited:noEvent];
	XCTAssertFalse(tile.isPreviewing);
	XCTAssertEqual(tile.subviews.count, subviews);
	XCTAssertNil([self previewLayerOf:tile]);
	XCTAssertNoThrow([tile stopPreview]);
}

/*! @abstract A tile with no preview movie starts nothing. */
- (void)testATileWithoutAPreviewStartsNothing
{
	FxGripPresetTileView *tile = [self tile];
	tile.preset = [self mediaPresetNamed:@"Still"];
	[tile startPreview];
	XCTAssertFalse(tile.isPreviewing);
}

/*! @abstract A preview stops when the tile takes another preset, is reused by the collection, or leaves its window. */
- (void)testThePreviewStopsWhenTheTileIsReused
{
	[self movieNamedOrSkip:@"Motion.mov"];
	FxGripPresetBrowserItem *item = [[FxGripPresetBrowserItem alloc] init];
	FxGripPreset *motion = [self mediaPresetNamed:@"Motion"];
	item.representedObject = motion;
	FxGripPresetTileView *tile = item.tileView;
	XCTAssertEqual(tile.preset, motion);

	[tile startPreview];
	tile.preset = [self mediaPresetNamed:@"Still"];
	XCTAssertFalse(tile.isPreviewing);

	tile.preset = motion;
	[tile startPreview];
	[item prepareForReuse];
	XCTAssertFalse(tile.isPreviewing);

	// The collection clears a reused item's represented object.
	item.representedObject = motion;
	NSWindow *window = [self windowHosting:tile];
	[tile startPreview];
	XCTAssertTrue(tile.isPreviewing);
	window.contentView = nil;
	XCTAssertFalse(tile.isPreviewing);
}

/*! @abstract A selected item marks its tile, which draws the selection ring. */
- (void)testASelectedItemMarksItsTile
{
	FxGripPresetBrowserItem *item = [[FxGripPresetBrowserItem alloc] init];
	item.representedObject = [self mediaPresetNamed:@"Ember"];
	FxGripPresetTileView *tile = item.tileView;
	XCTAssertFalse(tile.isSelected);
	XCTAssertNoThrow([tile cacheDisplayInRect:tile.bounds toBitmapImageRep:[tile bitmapImageRepForCachingDisplayInRect:tile.bounds]]);

	item.selected = YES;
	XCTAssertTrue(tile.isSelected);
	NSBitmapImageRep *rep = [tile bitmapImageRepForCachingDisplayInRect:tile.bounds];
	[tile cacheDisplayInRect:tile.bounds toBitmapImageRep:rep];
	// The ring runs two points outside the image, whose left edge sits four points in.
	NSColor *ring = [rep colorAtX:(NSInteger)(2 * rep.pixelsWide / tile.bounds.size.width) y:rep.pixelsHigh / 3];
	XCTAssertGreaterThan(ring.alphaComponent, 0.5);

	item.selected = NO;
	XCTAssertFalse(tile.isSelected);
}

/*! @abstract A tile installs one tracking area that follows its visible rectangle. */
- (void)testATileTracksThePointer
{
	FxGripPresetTileView *tile = [self tile];
	[tile updateTrackingAreas];
	[tile updateTrackingAreas];
	XCTAssertEqual(tile.trackingAreas.count, (NSUInteger)1);
	XCTAssertTrue(tile.trackingAreas.firstObject.options & NSTrackingMouseEnteredAndExited);
	XCTAssertTrue(tile.trackingAreas.firstObject.options & NSTrackingActiveAlways);
}

@end
