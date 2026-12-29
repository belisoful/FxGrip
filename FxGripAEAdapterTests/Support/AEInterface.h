// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  AEInterface.h
	@brief What the user does to an effect, and what the effect shows the user.
*/
#pragma once

#include "../../FxGripAEAdapter/bridge/src/FxGripAEEffect.h"

#import "AEAssert.h"

/*! Takes the alerts and answers the color picker while it lives. */
class AEInterface {
public:
	AEInterface()
	{
		auto &shared = aegrip::fxplug::UserInterface::shared();
		former_ = shared;
		shared.showMessage = [this](const std::string &effect, const std::string &text) { messages.push_back(effect + ": " + text); };
		shared.pickColor = [this](const std::string &, const aegrip::RGB &start) {
			offered = start;
			return picked;
		};
	}
	~AEInterface() { aegrip::fxplug::UserInterface::shared() = former_; }
	AEInterface(const AEInterface &) = delete;
	AEInterface &operator=(const AEInterface &) = delete;

	std::vector<std::string> messages;
	aegrip::RGB offered;
	std::optional<aegrip::RGB> picked;

private:
	aegrip::fxplug::UserInterface former_;
};

/*! Presses a button of the panel as the host does. */
inline void AEClick(AETestHost *host, UInt32 identifier)
{
	SEL selector = NSSelectorFromString(host[identifier].configuration[@"selector"]);
	IMP click = [host.effect methodForSelector:selector];
	reinterpret_cast<void (*)(id, SEL)>(click)(host.effect, selector);
}

/*! Sets a value as the user does. */
inline void AEChange(AETestHost *host, UInt32 identifier, NSArray *value)
{
	host[identifier].value = value;
	NSError *error = nil;
	[host.effect parameterChanged:identifier atTime:host.now error:&error];
}

/*! Runs the main thread until something is true, or for two seconds. */
inline bool AEWaitUntil(BOOL (^done)(void))
{
	for (int i = 0; i < 200 && !done(); ++i) {
		[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
	}
	return done();
}

/*! Runs what waits for the main thread. */
inline void AEWait()
{
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}
