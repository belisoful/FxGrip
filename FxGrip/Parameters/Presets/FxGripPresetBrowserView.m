/*!
	@file       FxGripPresetBrowserView.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripPresetBrowserView
	@abstract   Implements the preset browser: its sections, tiles, thumbnails, and previews.
	@discussion Introduced in FxGrip 0.1.0. A collection view lays the tiles out under pinned
	            section headers. Each tile loads its thumbnail off the main thread and plays its
	            preview through a looping, muted player while the pointer is over it.
*/

#import "FxGripPresetBrowserView.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>

static const NSSize kFxGripPresetTileImageSize = {160, 90};
static const CGFloat kFxGripPresetTileRingInset = 4;
static const CGFloat kFxGripPresetTileLabelGap = 4;
static const CGFloat kFxGripPresetTileLabelHeight = 18;
static const CGFloat kFxGripPresetTileSpacing = 12;
static const CGFloat kFxGripPresetHeaderHeight = 28;
static const CGFloat kFxGripPresetSearchMargin = 10;
// Thumbnails are decoded for a 2x display.
static const CGFloat kFxGripPresetThumbnailPixels = 320;

static NSUserInterfaceItemIdentifier const kFxGripPresetTileIdentifier = @"FxGripPresetBrowserItem";
static NSUserInterfaceItemIdentifier const kFxGripPresetHeaderIdentifier = @"FxGripPresetBrowserHeaderView";

static NSSize FxGripPresetTileSize(void)
{
	return NSMakeSize(kFxGripPresetTileImageSize.width + 2 * kFxGripPresetTileRingInset,
					  kFxGripPresetTileImageSize.height + 2 * kFxGripPresetTileRingInset
					  + kFxGripPresetTileLabelGap + kFxGripPresetTileLabelHeight);
}


#pragma mark - Sections

@implementation FxGripPresetBrowserSection

- (instancetype)initWithTitle:(NSString *)title presets:(NSArray<FxGripPreset *> *)presets
{
	self = [super init];
	if (self != nil) {
		_title = [title copy];
		_presets = [presets copy];
	}
	return self;
}

+ (BOOL)text:(nullable NSString *)text containsSearchText:(NSString *)searchText
{
	if (text == nil) {
		return NO;
	}
	return [text rangeOfString:searchText options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound;
}

+ (BOOL)preset:(FxGripPreset *)preset matchesSearchText:(NSString *)searchText
{
	if (preset.name.length == 0) {
		return NO;
	}
	if (searchText.length == 0) {
		return YES;
	}
	return [self text:preset.name containsSearchText:searchText] || [self text:preset.category containsSearchText:searchText];
}

+ (NSArray<FxGripPreset *> *)presets:(NSArray<FxGripPreset *> *)presets matchingSearchText:(NSString *)searchText
{
	NSMutableArray<FxGripPreset *> *matches = [NSMutableArray arrayWithCapacity:presets.count];
	for (FxGripPreset *preset in presets) {
		if ([self preset:preset matchesSearchText:searchText]) {
			[matches addObject:preset];
		}
	}
	return matches;
}

+ (NSArray<FxGripPresetBrowserSection *> *)sectionsWithUserPresets:(NSArray<FxGripPreset *> *)userPresets
													 pluginPresets:(NSArray<FxGripPreset *> *)pluginPresets
														searchText:(nullable NSString *)searchText
{
	NSString *search = [searchText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
	NSMutableArray<FxGripPresetBrowserSection *> *sections = [NSMutableArray array];

	NSArray<FxGripPreset *> *user = [self presets:userPresets matchingSearchText:search];
	if (user.count > 0) {
		NSString *title = NSLocalizedString(kFxPresetBrowserSection_User, kFxPresetBrowserSection_User);
		[sections addObject:[[self alloc] initWithTitle:title presets:user]];
	}

	NSMutableArray<NSString *> *titles = [NSMutableArray array];
	NSMutableDictionary<NSString *, NSMutableArray<FxGripPreset *> *> *byTitle = [NSMutableDictionary dictionary];
	for (FxGripPreset *preset in [self presets:pluginPresets matchingSearchText:search]) {
		NSString *title = preset.category.length > 0
			? preset.category
			: NSLocalizedString(kFxPresetBrowserSection_BuiltIn, kFxPresetBrowserSection_BuiltIn);
		if (byTitle[title] == nil) {
			byTitle[title] = [NSMutableArray array];
			[titles addObject:title];
		}
		[byTitle[title] addObject:preset];
	}
	for (NSString *title in titles) {
		[sections addObject:[[self alloc] initWithTitle:title presets:byTitle[title]]];
	}
	return sections;
}

@end


#pragma mark - Tile

/*! One preset tile: the thumbnail, the preview that plays over it, and the name. */
@interface FxGripPresetTileView : NSView
@property (strong, nullable, nonatomic) FxGripPreset *preset;
@property (assign, nonatomic, getter=isSelected) BOOL selected;
@property (readonly, nonatomic) NSImageView *imageView;
@property (readonly, nonatomic) NSTextField *nameField;
@property (readonly, nonatomic, getter=isPreviewing) BOOL previewing;
- (void)startPreview;
- (void)stopPreview;
@end

@interface FxGripPresetTileView ()
@property (copy, nullable, nonatomic) NSURL *previewURL;
@property (strong, nullable, nonatomic) NSView *previewView;
@property (strong, nullable, nonatomic) AVQueuePlayer *player;
@property (strong, nullable, nonatomic) AVPlayerLooper *looper;
@property (strong, nullable, nonatomic) NSTrackingArea *pointerTrackingArea;
@end

@implementation FxGripPresetTileView

- (instancetype)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		_imageView = [[NSImageView alloc] initWithFrame:self.imageFrame];
		_imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
		_imageView.imageFrameStyle = NSImageFrameNone;
		[self addSubview:_imageView];

		_nameField = [NSTextField labelWithString:@""];
		_nameField.frame = NSMakeRect(0, 0, frame.size.width, kFxGripPresetTileLabelHeight);
		_nameField.alignment = NSTextAlignmentCenter;
		_nameField.lineBreakMode = NSLineBreakByTruncatingMiddle;
		_nameField.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		[self addSubview:_nameField];
	}
	return self;
}

/*! The image sits above the name, inset by the room the selection ring takes. */
- (NSRect)imageFrame
{
	return NSMakeRect(kFxGripPresetTileRingInset,
					  kFxGripPresetTileLabelHeight + kFxGripPresetTileLabelGap + kFxGripPresetTileRingInset,
					  kFxGripPresetTileImageSize.width, kFxGripPresetTileImageSize.height);
}

+ (NSImage *)placeholderImage
{
	return [NSImage imageWithSystemSymbolName:@"slider.horizontal.3" accessibilityDescription:nil];
}

- (void)setPreset:(nullable FxGripPreset *)preset
{
	[self stopPreview];
	_preset = preset;
	self.previewURL = preset.previewURL;
	self.nameField.stringValue = preset.name ?: @"";
	self.toolTip = preset.name;
	self.accessibilityLabel = preset.name;
	self.imageView.image = self.class.placeholderImage;
	[self loadThumbnailForPreset:preset];
}

- (void)setSelected:(BOOL)selected
{
	_selected = selected;
	self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
	if (!self.selected) {
		return;
	}
	NSRect ring = NSInsetRect(self.imageFrame, -kFxGripPresetTileRingInset / 2, -kFxGripPresetTileRingInset / 2);
	NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:ring xRadius:4 yRadius:4];
	path.lineWidth = kFxGripPresetTileRingInset / 2;
	[NSColor.controlAccentColor setStroke];
	[path stroke];
}

#pragma mark Thumbnail

- (void)loadThumbnailForPreset:(nullable FxGripPreset *)preset
{
	NSURL *thumbnailURL = preset.thumbnailURL;
	if (thumbnailURL != nil) {
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
			NSImage *image = [FxGripPresetBrowserView thumbnailImageAtURL:thumbnailURL maxPixelSize:kFxGripPresetThumbnailPixels];
			[self showImage:image forPreset:preset];
		});
		return;
	}
	NSURL *previewURL = self.previewURL;
	if (previewURL != nil) {
		[FxGripPresetBrowserView posterImageForMovieAtURL:previewURL maxPixelSize:kFxGripPresetThumbnailPixels completion:^(NSImage *image) {
			[self showImage:image forPreset:preset];
		}];
	}
}

/*! A tile is reused while its image loads, so the image is shown only when the tile still
	holds the preset the load began for. */
- (void)showImage:(nullable NSImage *)image forPreset:(FxGripPreset *)preset
{
	if (image == nil) {
		return;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		if (self.preset == preset) {
			self.imageView.image = image;
		}
	});
}

#pragma mark Preview

- (BOOL)isPreviewing
{
	return self.player != nil;
}

- (void)startPreview
{
	NSURL *previewURL = self.previewURL;
	if (previewURL == nil || self.isPreviewing) {
		return;
	}
	AVQueuePlayer *player = [AVQueuePlayer queuePlayerWithItems:@[]];
	player.muted = YES;
	self.looper = [AVPlayerLooper playerLooperWithPlayer:player templateItem:[AVPlayerItem playerItemWithURL:previewURL]];
	self.player = player;

	AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:player];
	layer.videoGravity = AVLayerVideoGravityResizeAspect;
	NSView *previewView = [[NSView alloc] initWithFrame:self.imageFrame];
	previewView.layer = layer;
	previewView.wantsLayer = YES;
	[self addSubview:previewView positioned:NSWindowAbove relativeTo:self.imageView];
	self.previewView = previewView;
	[player play];
}

- (void)stopPreview
{
	if (!self.isPreviewing) {
		return;
	}
	[self.player pause];
	[self.looper disableLooping];
	[self.previewView removeFromSuperview];
	self.previewView = nil;
	self.looper = nil;
	self.player = nil;
}

- (void)updateTrackingAreas
{
	[super updateTrackingAreas];
	if (self.pointerTrackingArea != nil) {
		[self removeTrackingArea:self.pointerTrackingArea];
	}
	// The browser lives in a host window that is never key for the plug-in process.
	self.pointerTrackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
															  owner:self
														   userInfo:nil];
	[self addTrackingArea:self.pointerTrackingArea];
}

- (void)mouseEntered:(NSEvent *)event
{
	[self startPreview];
}

- (void)mouseExited:(NSEvent *)event
{
	[self stopPreview];
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	if (self.window == nil) {
		[self stopPreview];
	}
}

@end


/*! The collection item that owns one tile. */
@interface FxGripPresetBrowserItem : NSCollectionViewItem
@property (readonly, nonatomic) FxGripPresetTileView *tileView;
@end

@implementation FxGripPresetBrowserItem

- (void)loadView
{
	NSSize size = FxGripPresetTileSize();
	self.view = [[FxGripPresetTileView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
}

- (FxGripPresetTileView *)tileView
{
	return (FxGripPresetTileView *)self.view;
}

- (void)setRepresentedObject:(nullable id)representedObject
{
	[super setRepresentedObject:representedObject];
	self.tileView.preset = representedObject;
}

- (void)setSelected:(BOOL)selected
{
	[super setSelected:selected];
	self.tileView.selected = selected;
}

- (void)prepareForReuse
{
	[super prepareForReuse];
	[self.tileView stopPreview];
}

@end


/*! The pinned header that titles one section. */
@interface FxGripPresetBrowserHeaderView : NSView <NSCollectionViewElement>
@property (readonly, nonatomic) NSTextField *titleField;
@end

@implementation FxGripPresetBrowserHeaderView

- (instancetype)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		_titleField = [NSTextField labelWithString:@""];
		_titleField.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
		_titleField.frame = NSInsetRect(self.bounds, kFxGripPresetTileSpacing, 4);
		_titleField.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[self addSubview:_titleField];
	}
	return self;
}

// A pinned header covers the tiles that scroll under it.
- (void)drawRect:(NSRect)dirtyRect
{
	[NSColor.windowBackgroundColor setFill];
	NSRectFill(dirtyRect);
}

@end


#pragma mark - Browser

@interface FxGripPresetBrowserView () <NSCollectionViewDataSource, NSCollectionViewDelegate>
@property (readwrite, copy, nonatomic) NSArray<FxGripPresetBrowserSection *> *sections;
@property (copy, nonatomic) NSArray<FxGripPreset *> *userPresets;
@property (copy, nonatomic) NSArray<FxGripPreset *> *pluginPresets;
@property (strong, nonatomic) NSSearchField *searchField;
@property (strong, nonatomic) NSCollectionView *collectionView;
@property (assign, nonatomic) BOOL wasInWindow;
@end

@implementation FxGripPresetBrowserView

- (instancetype)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		[self buildSubviews];
	}
	return self;
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder
{
	self = [super initWithCoder:coder];
	if (self != nil) {
		[self buildSubviews];
	}
	return self;
}

- (void)buildSubviews
{
	_sections = @[];
	_userPresets = @[];
	_pluginPresets = @[];

	_searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
	_searchField.translatesAutoresizingMaskIntoConstraints = NO;
	_searchField.sendsSearchStringImmediately = YES;
	_searchField.target = self;
	_searchField.action = @selector(searchFieldChanged:);
	[self addSubview:_searchField];

	NSCollectionViewFlowLayout *layout = [[NSCollectionViewFlowLayout alloc] init];
	layout.itemSize = FxGripPresetTileSize();
	layout.minimumInteritemSpacing = kFxGripPresetTileSpacing;
	layout.minimumLineSpacing = kFxGripPresetTileSpacing;
	layout.sectionInset = NSEdgeInsetsMake(kFxGripPresetTileSpacing, kFxGripPresetTileSpacing, kFxGripPresetTileSpacing, kFxGripPresetTileSpacing);
	layout.headerReferenceSize = NSMakeSize(0, kFxGripPresetHeaderHeight);
	layout.sectionHeadersPinToVisibleBounds = YES;

	_collectionView = [[NSCollectionView alloc] initWithFrame:NSZeroRect];
	_collectionView.collectionViewLayout = layout;
	_collectionView.selectable = YES;
	_collectionView.allowsEmptySelection = YES;
	_collectionView.allowsMultipleSelection = NO;
	_collectionView.backgroundColors = @[NSColor.clearColor];
	_collectionView.dataSource = self;
	_collectionView.delegate = self;
	[_collectionView registerClass:FxGripPresetBrowserItem.class forItemWithIdentifier:kFxGripPresetTileIdentifier];
	[_collectionView registerClass:FxGripPresetBrowserHeaderView.class
		forSupplementaryViewOfKind:NSCollectionElementKindSectionHeader
					withIdentifier:kFxGripPresetHeaderIdentifier];

	NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	scrollView.translatesAutoresizingMaskIntoConstraints = NO;
	scrollView.hasVerticalScroller = YES;
	scrollView.drawsBackground = NO;
	scrollView.documentView = _collectionView;
	[self addSubview:scrollView];

	[NSLayoutConstraint activateConstraints:@[
		[_searchField.topAnchor constraintEqualToAnchor:self.topAnchor constant:kFxGripPresetSearchMargin],
		[_searchField.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kFxGripPresetSearchMargin],
		[_searchField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kFxGripPresetSearchMargin],
		[scrollView.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:kFxGripPresetSearchMargin],
		[scrollView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
		[scrollView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
		[scrollView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
	]];
}

#pragma mark Content

- (void)setUserPresets:(NSArray<FxGripPreset *> *)userPresets pluginPresets:(NSArray<FxGripPreset *> *)pluginPresets
{
	self.userPresets = userPresets;
	self.pluginPresets = pluginPresets;
	[self rebuildSections];
}

- (void)setSearchText:(nullable NSString *)searchText
{
	_searchText = [searchText copy];
	if (![self.searchField.stringValue isEqualToString:searchText ?: @""]) {
		self.searchField.stringValue = searchText ?: @"";
	}
	[self rebuildSections];
}

- (void)searchFieldChanged:(NSSearchField *)sender
{
	self.searchText = sender.stringValue;
}

- (void)setSelectedPresetName:(nullable NSString *)selectedPresetName
{
	_selectedPresetName = [selectedPresetName copy];
	[self showSelection];
}

- (void)rebuildSections
{
	self.sections = [FxGripPresetBrowserSection sectionsWithUserPresets:self.userPresets
														  pluginPresets:self.pluginPresets
															 searchText:self.searchText];
	[self.collectionView reloadData];
	[self showSelection];
}

- (nullable NSIndexPath *)indexPathOfPresetNamed:(nullable NSString *)name
{
	if (name == nil) {
		return nil;
	}
	NSArray<FxGripPresetBrowserSection *> *sections = self.sections;
	for (NSUInteger section = 0; section < sections.count; section++) {
		NSArray<FxGripPreset *> *presets = sections[section].presets;
		for (NSUInteger item = 0; item < presets.count; item++) {
			if ([presets[item].name isEqualToString:name]) {
				return [NSIndexPath indexPathForItem:(NSInteger)item inSection:(NSInteger)section];
			}
		}
	}
	return nil;
}

- (void)showSelection
{
	NSIndexPath *indexPath = [self indexPathOfPresetNamed:self.selectedPresetName];
	self.collectionView.selectionIndexPaths = indexPath != nil ? [NSSet setWithObject:indexPath] : [NSSet set];
}

- (FxGripPreset *)presetAtIndexPath:(NSIndexPath *)indexPath
{
	return self.sections[(NSUInteger)indexPath.section].presets[(NSUInteger)indexPath.item];
}

#pragma mark Collection view

- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)collectionView
{
	return (NSInteger)self.sections.count;
}

- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
	return (NSInteger)self.sections[(NSUInteger)section].presets.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath
{
	NSCollectionViewItem *item = [collectionView makeItemWithIdentifier:kFxGripPresetTileIdentifier forIndexPath:indexPath];
	item.representedObject = [self presetAtIndexPath:indexPath];
	return item;
}

- (NSView *)collectionView:(NSCollectionView *)collectionView
	viewForSupplementaryElementOfKind:(NSCollectionViewSupplementaryElementKind)kind
						  atIndexPath:(NSIndexPath *)indexPath
{
	FxGripPresetBrowserHeaderView *header = [collectionView makeSupplementaryViewOfKind:kind
																		 withIdentifier:kFxGripPresetHeaderIdentifier
																		   forIndexPath:indexPath];
	header.titleField.stringValue = self.sections[(NSUInteger)indexPath.section].title;
	return header;
}

- (void)collectionView:(NSCollectionView *)collectionView didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths
{
	NSIndexPath *indexPath = indexPaths.anyObject;
	if (indexPath == nil) {
		return;
	}
	FxGripPreset *preset = [self presetAtIndexPath:indexPath];
	// The setter selects the first tile with the name, which moves the selection off the
	// clicked tile when two presets share a name.
	_selectedPresetName = [preset.name copy];
	if (self.presetHandler != nil) {
		self.presetHandler(preset);
	}
}

#pragma mark Window

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	if (self.window != nil) {
		self.wasInWindow = YES;
		return;
	}
	if (!self.wasInWindow) {
		return;
	}
	self.wasInWindow = NO;
	if (self.closeHandler != nil) {
		self.closeHandler();
	}
}

#pragma mark Images

+ (nullable NSImage *)thumbnailImageAtURL:(NSURL *)url maxPixelSize:(CGFloat)maxPixelSize
{
	CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
	if (source == NULL) {
		return nil;
	}
	NSDictionary *options = @{
		(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
		(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
		(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(maxPixelSize),
	};
	CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
	CFRelease(source);
	if (thumbnail == NULL) {
		return nil;
	}
	NSImage *image = [[NSImage alloc] initWithCGImage:thumbnail size:NSZeroSize];
	CGImageRelease(thumbnail);
	return image;
}

+ (void)posterImageForMovieAtURL:(NSURL *)url
					maxPixelSize:(CGFloat)maxPixelSize
					  completion:(void (^)(NSImage *_Nullable image))completion
{
	AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVAsset assetWithURL:url]];
	generator.appliesPreferredTrackTransform = YES;
	generator.maximumSize = CGSizeMake(maxPixelSize, maxPixelSize);
	[generator generateCGImageAsynchronouslyForTime:kCMTimeZero
								  completionHandler:^(CGImageRef _Nullable frame, CMTime actualTime, NSError *_Nullable error) {
		// The generator must outlive its request.
		(void)generator;
		completion(frame != NULL ? [[NSImage alloc] initWithCGImage:frame size:NSZeroSize] : nil);
	}];
}

@end
