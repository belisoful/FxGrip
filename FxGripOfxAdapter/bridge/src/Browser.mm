// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/effect/HostInstance.hpp>

#import <AppKit/AppKit.h>

OFXGRIP_NAMESPACE_BEGIN

bool openInBrowser(std::string_view url)
{
	@autoreleasepool {
		NSString *text = [[NSString alloc] initWithBytes:url.data() length:url.size() encoding:NSUTF8StringEncoding];
		NSURL *link = text.length == 0 ? nil : [NSURL URLWithString:text];
		return link != nil && [NSWorkspace.sharedWorkspace openURL:link];
	}
}

bool revealInFileBrowser(const std::filesystem::path& path)
{
	@autoreleasepool {
		if (path.empty()) {
			return false;
		}
		std::error_code failed;
		const bool isFolder = std::filesystem::is_directory(path, failed);
		NSURL *file = [NSURL fileURLWithFileSystemRepresentation:path.c_str() isDirectory:isFolder relativeToURL:nil];
		[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[file]];
		return true;
	}
}

OFXGRIP_NAMESPACE_END
