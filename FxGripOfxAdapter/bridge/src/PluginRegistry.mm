// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripOfxEffect.h"

#include <ofxgrip/bridge/NativeSlot.hpp>
#include <ofxgrip/ofx/effect/PluginRegistry.hpp>

#include <dlfcn.h>

#include <algorithm>

OFXGRIP_NAMESPACE_BEGIN

namespace {

/*! The bundle that holds an address. A test's or a framework's bundle counts as well. */
std::string bundlePathOf(const void* address)
{
	Dl_info info{};
	if (dladdr(address, &info) == 0 || info.dli_fname == nullptr) {
		return {};
	}
	@autoreleasepool {
		NSString *image = [NSFileManager.defaultManager stringWithFileSystemRepresentation:info.dli_fname length:strlen(info.dli_fname)];
		for (NSString *path = image.stringByDeletingLastPathComponent; path.length > 1; path = path.stringByDeletingLastPathComponent) {
			if ([NSFileManager.defaultManager fileExistsAtPath:[path stringByAppendingPathComponent:@"Contents/Info.plist"]]) {
				return path.fileSystemRepresentation;
			}
		}
	}
	return {};
}

}  // namespace

PluginRegistry::PluginRegistry() = default;
PluginRegistry::~PluginRegistry() = default;

/*! Never destroyed, because the host's threads can still call an effect while the process ends. */
PluginRegistry& PluginRegistry::instance()
{
	static PluginRegistry* registry = new PluginRegistry;
	return *registry;
}

int PluginRegistry::add(std::vector<std::unique_ptr<NativeSlot>> slots)
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	if (slots.empty()) {
		return -1;
	}
	const std::string& identifier = slots.front()->registration().identifier;
	if (std::any_of(slots_.begin(), slots_.end(), [&](const auto& slot) { return slot->registration().identifier == identifier; })) {
		NSLog(@"OfxGrip: %s is registered twice, and the second one is left out", identifier.c_str());
		return -1;
	}
	const int first = static_cast<int>(slots_.size());
	for (std::unique_ptr<NativeSlot>& slot : slots) {
		FxGripOfxMakeClasses(slot.get());
		slots_.push_back(std::move(slot));
	}
	return first;
}

int PluginRegistry::count() const
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	return static_cast<int>(slots_.size());
}

NativeSlot* PluginRegistry::slot(int index) const
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	return index >= 0 && static_cast<std::size_t>(index) < slots_.size() ? slots_[static_cast<std::size_t>(index)].get() : nullptr;
}

NativeSlot* PluginRegistry::slot(const std::string& identifier, unsigned major) const
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	const auto found = std::find_if(slots_.begin(), slots_.end(), [&](const auto& slot) { return slot->registration().identifier == identifier && slot->registration().major == major; });
	return found == slots_.end() ? nullptr : found->get();
}

bool PluginRegistry::runRegistration(void (*registerFunction)()) noexcept
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	try {
		registeringBundle_ = bundlePathOf(reinterpret_cast<const void*>(registerFunction));
		registerFunction();
	} catch (const std::exception& e) {
		NSLog(@"OfxGrip: registering the effects threw: %s", e.what());
	} catch (...) {
		NSLog(@"OfxGrip: registering the effects threw an unknown exception");
	}
	registeringBundle_.clear();
	return true;
}

int registerEffect(EffectRegistration registration, EffectMaker make)
{
	if (registration.identifier.empty() || !make) {
		return -1;
	}
	std::vector<unsigned> majors{registration.major};
	for (const unsigned major : registration.deprecatedMajors) {
		if (major < registration.major && std::find(majors.begin(), majors.end(), major) == majors.end()) {
			majors.push_back(major);
		}
	}
	std::vector<EffectVersion> versions;
	for (const unsigned major : majors) {
		EffectVersion& version = versions.emplace_back(EffectVersion{registration, make});
		version.registration.major = major;
	}
	return registerEffectVersions(std::move(versions));
}

int registerEffectVersions(std::vector<EffectVersion> versions)
{
	const auto invalid = [&](const EffectVersion& version) { return version.registration.identifier.empty() || version.registration.identifier != versions.front().registration.identifier || !version.make; };
	if (versions.empty() || std::any_of(versions.begin(), versions.end(), invalid)) {
		return -1;
	}
	unsigned newest = 0;
	for (const EffectVersion& version : versions) {
		newest = std::max(newest, version.registration.major);
	}
	const auto renderLock = std::make_shared<std::recursive_mutex>();
	std::vector<std::unique_ptr<NativeSlot>> slots;
	for (EffectVersion& version : versions) {
		const bool old = version.registration.major < newest;
		slots.push_back(std::make_unique<NativeSlot>(std::move(version), PluginRegistry::instance().registeringBundle(), renderLock));
		slots.back()->setDeprecated(old);
	}
	return PluginRegistry::instance().add(std::move(slots));
}

OFXGRIP_NAMESPACE_END
