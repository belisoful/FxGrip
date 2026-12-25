/*!
	@file       FxGripPresetBrowserView.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripPresetBrowserView
	@abstract   A searchable grid of presets with thumbnails and looping video previews.
	@discussion Introduced in FxGrip 0.1.0. The view lists the user presets and the plugin presets
	            of one tag as tiles, grouped into sections. A tile shows the preset's thumbnail
	            and plays its preview movie while the pointer rests on it. Selecting a tile
	            reports the preset to a handler.
*/

#ifndef FxGripPresetBrowserView_h
#define FxGripPresetBrowserView_h

#import <AppKit/AppKit.h>
#import <FxGrip/FxGripPreset.h>

NS_ASSUME_NONNULL_BEGIN

/*! The title of the section that lists the user presets. */
#define kFxPresetBrowserSection_User		@"My Presets"
/*! The title of the section that lists the plugin presets that name no category. */
#define kFxPresetBrowserSection_BuiltIn		@"Built-in Presets"

/*!
	@class      FxGripPresetBrowserSection
	@abstract   One titled group of presets in the preset browser.
	@discussion Introduced in FxGrip 0.1.0. The class method builds the browser's sections from
				the two preset sources and a search string.
*/
@interface FxGripPresetBrowserSection : NSObject

/*! The section title. */
@property (readonly, copy, nonatomic) NSString *title;
/*! The presets in the section, in display order. */
@property (readonly, copy, nonatomic) NSArray<FxGripPreset *> *presets;

- (instancetype)initWithTitle:(NSString *)title presets:(NSArray<FxGripPreset *> *)presets NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/*!
	@method		sectionsWithUserPresets:pluginPresets:searchText:
	@abstract	Groups presets into the browser's sections.
	@discussion	Introduced in FxGrip 0.1.0. The user presets form the first section, titled
				`kFxPresetBrowserSection_User`. Each plugin preset category follows as its own
				section, in the order the categories first appear. A plugin preset that names
				no category joins the `kFxPresetBrowserSection_BuiltIn` section. A preset with
				no name is left out, and a section with no presets is omitted.

	A search string keeps the presets whose name or category contains it, ignoring case
	and diacritics. A nil or blank string keeps every preset.
	@param		userPresets		The presets from the managed user folder.
	@param		pluginPresets	The presets the plugin ships.
	@param		searchText		The search string, or nil.
	@return		The sections, in display order. */
+ (NSArray<FxGripPresetBrowserSection *> *)sectionsWithUserPresets:(NSArray<FxGripPreset *> *)userPresets
													 pluginPresets:(NSArray<FxGripPreset *> *)pluginPresets
														searchText:(nullable NSString *)searchText;

@end


/*!
	@class      FxGripPresetBrowserView
	@abstract   A searchable grid of presets with thumbnails and looping video previews.
	@discussion Introduced in FxGrip 0.1.0. The view holds a search field above a collection of
				tiles, one per preset, under a pinned header per section.

	- thumbnail → the preset's `thumbnailURL`, scaled down off the main thread
	- no thumbnail and a preview movie → the movie's first frame
	- neither → a placeholder symbol
	- pointer over a tile → the preset's `previewURL` plays muted and loops; it stops when
	  the pointer leaves

	Selecting a tile, by click or from the keyboard, calls `presetHandler`. The view applies
	nothing itself. ``FxGripPresetsParameter`` presents it in the plug-in's host window when
	its configuration sets `kFxParameterProperty_PresetBrowser`.
*/
@interface FxGripPresetBrowserView : NSView

/*!
	@method		setUserPresets:pluginPresets:
	@abstract	Replaces the presets the browser lists and rebuilds the tiles.
	@param		userPresets		The presets from the managed user folder.
	@param		pluginPresets	The presets the plugin ships. */
- (void)setUserPresets:(NSArray<FxGripPreset *> *)userPresets pluginPresets:(NSArray<FxGripPreset *> *)pluginPresets;

/*! The sections on display, after the search string is applied. */
@property (readonly, copy, nonatomic) NSArray<FxGripPresetBrowserSection *> *sections;

/*! The search string. Setting it filters the tiles and updates the search field. */
@property (copy, nullable, nonatomic) NSString *searchText;

/*! The name of the preset shown as selected. The first tile with the name is highlighted. */
@property (copy, nullable, nonatomic) NSString *selectedPresetName;

/*! Called on the main thread with the preset the user selects. */
@property (copy, nullable, nonatomic) void (^presetHandler)(FxGripPreset *preset);

/*! Called on the main thread when the view leaves its window, which is how a host window
	reports that the user closed it. */
@property (copy, nullable, nonatomic) void (^closeHandler)(void);

/*!
	@method		thumbnailImageAtURL:maxPixelSize:
	@abstract	Reads an image file scaled down to a tile.
	@discussion	Introduced in FxGrip 0.1.0. The image is decoded at the reduced size, so a large
				file costs little memory. The call is synchronous and safe on any thread.
	@param		url				The image file.
	@param		maxPixelSize	The longest side of the result, in pixels.
	@return		The image, or nil when the file is not a readable image. */
+ (nullable NSImage *)thumbnailImageAtURL:(NSURL *)url maxPixelSize:(CGFloat)maxPixelSize;

/*!
	@method		posterImageForMovieAtURL:maxPixelSize:completion:
	@abstract	Reads the first frame of a movie file scaled down to a tile.
	@discussion	Introduced in FxGrip 0.1.0. The completion runs on an arbitrary thread.
	@param		url				The movie file.
	@param		maxPixelSize	The longest side of the result, in pixels.
	@param		completion		Receives the frame, or nil when the file is not a readable movie. */
+ (void)posterImageForMovieAtURL:(NSURL *)url
					maxPixelSize:(CGFloat)maxPixelSize
					  completion:(void (^)(NSImage *_Nullable image))completion;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripPresetBrowserView_h */
