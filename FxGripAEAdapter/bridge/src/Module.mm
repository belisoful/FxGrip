// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "Module.hpp"
#include "RemoteWindow.hpp"

#include "Frameworks.hpp"

#import "FxGripAEEffect.h"
#import "FxGripAEOverlay.h"
#include "AEGripClassNames.h"

#import <CommonCrypto/CommonDigest.h>
#include "HostFramework.hpp"
#import <objc/runtime.h>

#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/ae/effect/RenderFrame.hpp>
#include <aegrip/core/MacClassNames.hpp>
#include <aegrip/gpu/MetalKernelBackend.hpp>
#include <aegrip/gpu/MetalLiveImage.hpp>
#include <aegrip/gpu/MetalWatermark.hpp>

#include <algorithm>
#include <array>
#include <cctype>
#include <set>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

struct Modules {
	std::mutex mutex;
	std::vector<std::unique_ptr<Module>> all;
	const char* groupName{nullptr};
	const char* groupUuid{nullptr};
};

/*! Never destroyed: a host thread can still ask while the process ends. */
Modules& modules()
{
	static Modules& shared = *new Modules;
	return shared;
}

/*! The effect's class and its file as a class name. Two sources can use one name for their class. */
std::string classNameFor(std::string_view effectClass, std::string_view file)
{
	file = file.substr(file.find_last_of('/') + 1);
	file = file.substr(0, file.find('.'));
	std::string name = "FxGripAE_";
	name.append(file).append("_").append(effectClass);
	std::replace_if(name.begin(), name.end(), [](char c) { return std::isalnum(static_cast<unsigned char>(c)) == 0; }, '_');
	return name;
}

void registerMetal()
{
	static std::once_flag once;
	std::call_once(once, [] {
		MetalKernelBackend::registerWithEngine();
		metal::registerMetalLivePublisher();
		registerGpuWatermark(GpuApi::Metal, [](const GpuImage& image, const RectI& window, Point2D frameSize, const Watermark& mark) {
			return metal::metalWatermark(image, window, frameSize, {}, mark, false);
		});
	});
}

/*! Names what an effect asks for and FxPlug has no counterpart of. The effect works without it. */
void logOmissions(const EffectDescriptor& effect)
{
	const auto omit = [&effect](bool asked, const char* what) {
		if (asked) {
			logOnce(effect.name + ": " + what);
		}
	};
	omit(effect.dynamicFlags, "FxPlug takes an effect's properties once, so dynamicFlags is not asked and the declared flags hold.");
	omit(effect.readsClip, "FxPlug names no clip, media file or track, so PreRender::clip is empty.");
	omit(effect.externalDependencies, "FxPlug collects no dependencies, so externalDependencies is not asked.");
}

}  // namespace

EffectEntry::EffectEntry(Make make, const char* effectClass, const char* file) noexcept
{
	@autoreleasepool {
		setMacClassPrefix("FxGripAE_");
		registerRemoteWindows();
		const std::string wanted = classNameFor(effectClass, file);
		std::string name = wanted;
		for (int copy = 2; objc_lookUpClass(name.c_str()) != Nil; ++copy) {
			name = wanted + "_" + std::to_string(copy);
		}
		if (name != wanted) {
			NSLog(@"FxGripAEAdapter: two effects make the class %s. One of them gets the name %s, which depends on the order of the files.", wanted.c_str(), name.c_str());
		}
		auto module = std::make_unique<Module>(make, name);
		const std::string overlayName = module->overlayClassName();
		{
			const std::lock_guard lock(modules().mutex);
			modules().all.push_back(std::move(module));
		}
		Class plugin = objc_allocateClassPair(FxGripAEEffect.class, name.c_str(), 0);
		class_addProtocol(plugin, @protocol(FxGripRegisteredPlugin));
		objc_registerClassPair(plugin);
		objc_registerClassPair(objc_allocateClassPair(FxGripAEOverlay.class, overlayName.c_str(), 0));
	}
}

PluginGroup::PluginGroup(const char* name, const char* uuid) noexcept
{
	const std::lock_guard lock(modules().mutex);
	modules().groupName = name;
	modules().groupUuid = uuid;
}

NSString* groupName()
{
	const std::lock_guard lock(modules().mutex);
	return modules().groupName == nullptr ? nil : @(modules().groupName);
}

NSString* groupUuid()
{
	const std::lock_guard lock(modules().mutex);
	return modules().groupUuid == nullptr ? nil : @(modules().groupUuid);
}

std::uint32_t hostIdOf(const ParamSpec& spec) noexcept
{
	return spec.id == kParameterIdInstanceState ? kInstanceStateId : static_cast<std::uint32_t>(spec.id);
}

std::shared_ptr<const EffectDeclaration> Module::declaration()
{
	std::call_once(declared_, [this] {
		try {
			declare();
		} catch (...) {
			systemLog().error(className_ + ": " + caught().describe());
		}
	});
	return declaration_;
}

void Module::declare()
{
	std::vector<Error> problems;
	std::shared_ptr<const EffectDeclaration> made = EffectDeclaration::make(make_(), problems);
	if (made != nullptr) {
		std::vector<Error> clashes = problemsOfParameters(made->params());
		if (!clashes.empty()) {
			made = nullptr;
		}
		problems.insert(problems.end(), std::make_move_iterator(clashes.begin()), std::make_move_iterator(clashes.end()));
	}
	for (const Error& problem : problems) {
		systemLog().error(className_ + ": " + problem.describe());
	}
	if (made == nullptr) {
		return;
	}
	for (const ParamSpec& spec : made->params().specs()) {
		specs_[hostIdOf(spec)] = &spec;
		if (spec.type == ParamType::Point3D) {
			specs_[hostIdOf(spec) + kDepthOffset] = &spec;
		}
	}
	logOmissions(made->descriptor());
	if (made->flags().has(EffectFlag::GpuFloat)) {
		registerMetal();
	}
	declaration_ = std::move(made);
}

std::vector<Error> Module::problemsOfParameters(const ParamTable& params)
{
	std::vector<Error> problems;
	std::map<std::uint32_t, std::string> taken{{kParameterDataId, "FxGrip's parameter data"}, {kOptionsButtonId, "the options button"}};
	const auto take = [&](std::uint32_t id, const std::string& name) {
		if (id < 1 || id > kFxParameterId_Maximum) {
			problems.push_back(Error::make(ErrorCode::InvalidParameter, "The effect's parameters do not fit into FxPlug.", "FxPlug takes identifiers from 1 to 9998").with("parameter", name).with("id", std::to_string(id)));
		} else if (const auto [place, isNew] = taken.emplace(id, name); !isNew) {
			problems.push_back(Error::make(ErrorCode::InvalidParameter, "Two parameters need one FxPlug identifier.", place->second + " has it").with("parameter", name).with("id", std::to_string(id)));
		}
	};
	for (const ParamSpec& spec : params.specs()) {
		take(hostIdOf(spec), spec.name.empty() ? "a parameter without a name" : spec.name);
		if (spec.type == ParamType::Point3D) {
			take(hostIdOf(spec) + kDepthOffset, "the depth of " + spec.name);
		}
	}
	return problems;
}

const ParamSpec* Module::specOf(std::uint32_t hostId)
{
	if (declaration() == nullptr) {
		return nullptr;
	}
	const auto found = specs_.find(hostId);
	return found == specs_.end() ? nullptr : found->second;
}

NSString* Module::uuid()
{
	return declaration() == nullptr ? nil : stableUuid(declaration_->descriptor().matchName);
}

NSString* Module::overlayUuid()
{
	return declaration() == nullptr ? nil : stableUuid(declaration_->descriptor().matchName + "\noverlay");
}

Module* moduleOf(Class pluginClass)
{
	const std::lock_guard lock(modules().mutex);
	for (Class c = pluginClass; c != Nil; c = class_getSuperclass(c)) {
		const std::string_view name = class_getName(c);
		for (const std::unique_ptr<Module>& module : modules().all) {
			if (module->className() == name || module->overlayClassName() == name) {
				return module.get();
			}
		}
	}
	return nullptr;
}

Module* moduleNamed(std::string_view matchName)
{
	std::vector<Module*> all;
	{
		const std::lock_guard lock(modules().mutex);
		for (const std::unique_ptr<Module>& module : modules().all) {
			all.push_back(module.get());
		}
	}
	// An effect is made outside the lock, because its code can ask for another one.
	for (Module* module : all) {
		if (const auto declared = module->declaration(); declared != nullptr && declared->descriptor().matchName == matchName) {
			return module;
		}
	}
	return nullptr;
}

HostProfile hostProfile(bool hasScene)
{
	// No Adobe application has the identifier 0, so none of their quirks applies.
	HostProfile profile = HostProfile::forHost(0, {});
	for (const Capability capability : {Capability::SmartRender, Capability::MultiFrameRendering, Capability::ParameterWrites, Capability::OutputLargerThanLayer, Capability::Point3DParameter,
	                                    Capability::ButtonParameter, Capability::CustomUI, Capability::CustomUIOnStandardParameters, Capability::ParameterEnabledState, Capability::UserInterface}) {
		profile.setCapability(capability, true);
	}
	profile.setCapability(Capability::CompositionScene, hasScene);
	return profile;
}

NSString* stableUuid(const std::string& name)
{
	static constexpr std::array<std::uint8_t, 16> kNamespace{0x7c, 0x1f, 0x0b, 0x5e, 0x92, 0x3a, 0x4d, 0x0c, 0x8e, 0x57, 0x21, 0xb4, 0x6f, 0x90, 0xd3, 0x18};
	std::vector<std::uint8_t> text(kNamespace.begin(), kNamespace.end());
	text.insert(text.end(), name.begin(), name.end());
	std::array<std::uint8_t, CC_SHA1_DIGEST_LENGTH> digest{};
	CC_SHA1(text.data(), static_cast<CC_LONG>(text.size()), digest.data());
	digest[6] = static_cast<std::uint8_t>((digest[6] & 0x0F) | 0x50);
	digest[8] = static_cast<std::uint8_t>((digest[8] & 0x3F) | 0x80);
	return [[NSUUID alloc] initWithUUIDBytes:digest.data()].UUIDString;
}

NSString* toNSString(const std::string& text)
{
	NSString* made = [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
	return made != nil ? made : @"";
}

std::string fromNSString(NSString* text)
{
	const char* utf8 = text.UTF8String;
	return utf8 == nullptr ? std::string() : std::string(utf8);
}

NSError* toNSError(const Error& error)
{
	NSMutableDictionary* info = [NSMutableDictionary dictionary];
	info[NSLocalizedDescriptionKey] = toNSString(error.message());
	if (!error.developerMessage().empty()) {
		info[NSLocalizedFailureReasonErrorKey] = toNSString(error.developerMessage());
	}
	return [NSError errorWithDomain:FxGripPlugErrorDomain code:kFxError_ThirdPartyDeveloperStart + static_cast<NSInteger>(error.code()) userInfo:info];
}

Error caught() noexcept
{
	try {
		throw;
	} catch (const AEGripException& failure) {
		return failure.error();
	} catch (const std::exception& failure) {
		return Error::make(ErrorCode::Unknown, "The effect failed.", failure.what());
	} catch (...) {
		return Error::make(ErrorCode::Unknown, "The effect failed.", "an exception of an unknown type");
	}
}

void logOnce(const std::string& text)
{
	static std::mutex mutex;
	static std::set<std::string>& said = *new std::set<std::string>;
	const std::lock_guard lock(mutex);
	if (said.insert(text).second) {
		systemLog().warning(text);
	}
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
