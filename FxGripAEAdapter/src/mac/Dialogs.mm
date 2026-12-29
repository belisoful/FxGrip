// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// The Mac dialogs. This module defines no Objective-C class.
#include <aegrip/core/Dialogs.hpp>

#import <AppKit/AppKit.h>

#if !__has_feature(objc_arc)
#error "src/mac is compiled with -fobjc-arc"
#endif

AEGRIP_NAMESPACE_BEGIN

namespace {

NSString* stringOf(const std::string& utf8)
{
	NSString* text = [NSString stringWithUTF8String:utf8.c_str()];
	return text != nil ? text : @"";
}

/*! The text's view, inside its scroller. */
NSTextView* linesIn(NSScrollView* scroller, const std::string& text)
{
	NSTextView* view = [[NSTextView alloc] initWithFrame:scroller.contentView.bounds];
	view.richText = NO;
	view.allowsUndo = YES;
	view.automaticQuoteSubstitutionEnabled = NO;
	view.automaticDashSubstitutionEnabled = NO;
	view.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
	view.autoresizingMask = NSViewWidthSizable;
	view.string = stringOf(text);
	scroller.documentView = view;
	return view;
}

class MacDialogs final : public Dialogs {
public:
	std::optional<std::string> text(const TextPrompt& prompt) override
	{
		@autoreleasepool {
			NSAlert* alert = [[NSAlert alloc] init];
			alert.messageText = stringOf(prompt.title);
			[alert addButtonWithTitle:@"OK"];
			[alert addButtonWithTitle:@"Cancel"].keyEquivalent = @"\033";
			NSTextField* line = nil;
			NSTextView* lines = nil;
			if (prompt.multiline) {
				NSScrollView* scroller = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 140)];
				scroller.borderType = NSBezelBorder;
				scroller.hasVerticalScroller = YES;
				lines = linesIn(scroller, prompt.text);
				alert.accessoryView = scroller;
			} else {
				line = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
				line.stringValue = stringOf(prompt.text);
				alert.accessoryView = line;
			}
			[alert layout];
			alert.window.initialFirstResponder = prompt.multiline ? static_cast<NSView*>(lines) : line;
			if ([alert runModal] != NSAlertFirstButtonReturn) {
				return std::nullopt;
			}
			const char* utf8 = (prompt.multiline ? lines.string : line.stringValue).UTF8String;
			return std::string(utf8 == nullptr ? "" : utf8);
		}
	}

	std::optional<std::size_t> menu(const std::vector<ViewMenuItem>& items) override
	{
		@autoreleasepool {
			NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];
			menu.autoenablesItems = NO;
			for (std::size_t i = 0; i < items.size(); ++i) {
				if (items[i].title.empty()) {
					[menu addItem:[NSMenuItem separatorItem]];
					continue;
				}
				NSMenuItem* row = [[NSMenuItem alloc] initWithTitle:stringOf(items[i].title) action:nil keyEquivalent:@""];
				row.tag = static_cast<NSInteger>(i);
				row.enabled = items[i].enabled ? YES : NO;
				[menu addItem:row];
			}
			// A row without an action reports itself through the menu's highlight.
			if (![menu popUpMenuPositioningItem:nil atLocation:NSEvent.mouseLocation inView:nil]) {
				return std::nullopt;
			}
			NSMenuItem* chosen = menu.highlightedItem;
			return chosen == nil ? std::nullopt : std::optional(static_cast<std::size_t>(chosen.tag));
		}
	}
};

}  // namespace

std::shared_ptr<Dialogs> makeMacDialogs()
{
	return std::make_shared<MacDialogs>();
}

AEGRIP_NAMESPACE_END
