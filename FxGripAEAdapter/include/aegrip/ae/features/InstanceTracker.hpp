// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InstanceTracker.hpp
	@brief The applied effects of this process.

	Introduced in AEGrip 0.1.0. After Effects copies an effect's data for its render threads, so several copies
	stand for one applied effect. The tracker counts an effect once.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/ae/features/PerInstance.hpp>

#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The feature. */
class InstanceTracker final : public EffectFeature {
public:
	static constexpr int kPriority = kPriorityFirst;

	int priority() const noexcept override { return kPriority; }
	Error sequenceCreated(Instance& instance) const override { return add(instance); }
	Error sequenceRestored(Instance& instance) const override { return add(instance); }
	void sequenceDestroyed(const Instance& instance) const override { copies_.ended(instance.id()); }
	void sequenceRenamed(const std::string& from, const Instance& instance) const override { copies_.renamed(from, instance.id()); }

	/*! The identifiers of the live effects, in the order of the identifiers. A duplicated effect shares
	    its source's identifier until its first change. */
	std::vector<std::string> instances() const;

private:
	struct Nothing {};
	Error add(const Instance& instance) const;
	mutable PerInstance<Nothing> copies_;
};

AEGRIP_NAMESPACE_END
