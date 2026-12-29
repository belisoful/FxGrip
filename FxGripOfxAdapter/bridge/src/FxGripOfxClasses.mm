// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripOfxEffect.h"
#import "RemoteWindow.h"
#import "FxGripOfxOverlay.h"

#include <OfxGripClassNames.h>
#include <ofxgrip/bridge/PluginGroup.hpp>
#include <ofxgrip/core/MacClassNames.hpp>

#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

#include <algorithm>
#include <map>
#include <mutex>

// A plug-in that links the library gets the system libraries it needs, without a setting of its own.
#define FXGRIP_OFX_LINK(name) __asm__(".linker_option \"-framework\", \"" #name "\"")
FXGRIP_OFX_LINK(AppKit);
FXGRIP_OFX_LINK(AVFoundation);
FXGRIP_OFX_LINK(CoreGraphics);
FXGRIP_OFX_LINK(CoreMedia);
FXGRIP_OFX_LINK(CoreServices);
FXGRIP_OFX_LINK(CoreText);
FXGRIP_OFX_LINK(Foundation);
FXGRIP_OFX_LINK(ImageIO);
FXGRIP_OFX_LINK(Metal);
FXGRIP_OFX_LINK(SceneKit);
FXGRIP_OFX_LINK(Security);
FXGRIP_OFX_LINK(Vision);
FXGRIP_OFX_LINK(WebKit);
__asm__(".linker_option \"-lcompression\"");

using namespace ofxgrip;

namespace {

struct Classes {
	std::mutex mutex;
	std::map<const void *, NativeSlot *> slots;
	std::string groupName;
	std::string groupUUID;
};

/*! Never destroyed, because the host can ask a class while the process ends. */
Classes& classes()
{
	static Classes *shared = new Classes;
	return *shared;
}

/*! A name-based UUID (version 5) in the adapter's own namespace. The namespace never changes, because a
    saved project names a plug-in by the result. */
NSString *namedUUID(NSString *name)
{
	static const uuid_t kNamespace = {0x5D, 0x0C, 0x1F, 0x6E, 0x8B, 0x1A, 0x4E, 0x57, 0x9C, 0x43, 0x2E, 0x7F, 0x90, 0xB6, 0xD1, 0x38};
	NSMutableData *data = [NSMutableData dataWithBytes:kNamespace length:sizeof kNamespace];
	[data appendData:[name dataUsingEncoding:NSUTF8StringEncoding]];
	unsigned char digest[CC_SHA1_DIGEST_LENGTH];
	CC_SHA1(data.bytes, static_cast<CC_LONG>(data.length), digest);
	digest[6] = static_cast<unsigned char>((digest[6] & 0x0F) | 0x50);
	digest[8] = static_cast<unsigned char>((digest[8] & 0x3F) | 0x80);
	return [NSUUID.alloc initWithUUIDBytes:digest].UUIDString;
}

NSString *text(const std::string& value)
{
	return [NSString stringWithUTF8String:value.c_str()] ?: @"";
}

Class makeClass(NSString *name, Class base, NativeSlot *slot)
{
	Class made = objc_allocateClassPair(base, name.UTF8String, 0);
	if (made == Nil) {
		NSLog(@"OfxGrip: the class %@ exists already, so its effect is left out", name);
		return Nil;
	}
	{
		const std::lock_guard<std::mutex> lock(classes().mutex);
		classes().slots[(__bridge const void *)made] = slot;
	}
	objc_registerClassPair(made);
	return made;
}

}  // namespace

void ofxgrip::bridge::setPluginGroup(std::string name, std::string uuid)
{
	const std::lock_guard<std::mutex> lock(classes().mutex);
	classes().groupName = std::move(name);
	classes().groupUUID = std::move(uuid);
}

NSString *FxGripOfxClassName(const NativeSlot& slot)
{
	std::string name = "FxGripOfx_" + slot.registration().identifier + "_" + std::to_string(slot.registration().major);
	std::replace_if(name.begin(), name.end(), [](unsigned char c) { return std::isalnum(c) == 0; }, '_');
	return text(name);
}

NSString *FxGripOfxPluginUUID(const NativeSlot& slot, NSString *part)
{
	NSString *name = [NSString stringWithFormat:@"%@/%u", text(slot.registration().identifier), slot.registration().major];
	return namedUUID(part.length > 0 ? [name stringByAppendingFormat:@"/%@", part] : name);
}

void FxGripOfxMakeClasses(NativeSlot *slot)
{
	setMacClassPrefix(OFXGRIP_CLASS_PREFIX);
	setNativeWindowFactory(bridge::makeRemoteWindow);
	NSString *name = FxGripOfxClassName(*slot);
	if (makeClass(name, FxGripOfxEffect.class, slot) != Nil) {
		makeClass([name stringByAppendingString:@"_Overlay"], FxGripOfxOverlay.class, slot);
	}
}

NativeSlot *FxGripOfxSlotOfClass(Class cls)
{
	const std::lock_guard<std::mutex> lock(classes().mutex);
	for (; cls != Nil; cls = class_getSuperclass(cls)) {
		if (const auto found = classes().slots.find((__bridge const void *)cls); found != classes().slots.end()) {
			return found->second;
		}
	}
	return nullptr;
}

NSDictionary *FxGripOfxRegistration(Class cls, NativeSlot& slot, NSString *part, NSString *protocolName)
{
	const NativeSlot::Description& description = slot.description();
	const EffectRegistration& registration = slot.registration();
	NSString *groupName = nil;
	NSString *groupUUID = nil;
	{
		const std::lock_guard<std::mutex> lock(classes().mutex);
		groupName = text(classes().groupName);
		groupUUID = text(classes().groupUUID);
	}
	if (groupName.length == 0) {
		groupName = description.effect.grouping.empty() ? @"OfxGrip" : text(description.effect.grouping);
		groupUUID = namedUUID([@"group/" stringByAppendingString:groupName]);
	}
	NSString *label = text(description.effect.label);
	if (slot.deprecated()) {
		// FxPlug lists every plug-in, so a version kept for older projects says which one it is.
		label = [label stringByAppendingFormat:@" %u", registration.major];
	}
	if (part.length > 0) {
		label = [label stringByAppendingFormat:@" %@", part];
	}
	return @{
		kProPlugPlugIn_UuidProperty : FxGripOfxPluginUUID(slot, part),
		kProPlugPlugIn_ClassNameProperty : NSStringFromClass(cls),
		kProPlugPlugIn_DisplayNameProperty : label,
		kProPlugPlugIn_GroupUUIDProperty : groupUUID,
		kProPlugPlugInX_RegGroupNameProperty : groupName,
		kProPlugPlugIn_ProtocolNamesProperty : @[ protocolName ],
		kProPlugPlugIn_InfoStringProperty : text(description.effect.description),
		kProPlugPlugIn_VersionProperty : @(registration.major * 1000 + std::min(registration.minor, 99u) * 10),
	};
}
