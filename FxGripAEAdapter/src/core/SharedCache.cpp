// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/core/SharedCache.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

Result<std::shared_ptr<const void>> SharedCache::find(const Key& key, const std::function<Result<Computed<void>>()>& compute)
{
	const auto own = std::make_shared<Slot>();
	{
		std::unique_lock<std::mutex> lock(mutex_);
		for (;;) {
			const auto [entry, isNew] = entries_.try_emplace(key);
			if (isNew) {
				entry->second.slot = own;
				break;
			}
			const std::shared_ptr<Slot> slot = entry->second.slot;
			if (slot->state == State::Ready) {
				uses_.splice(uses_.begin(), uses_, entry->second.use);
				return slot->result.value;
			}
			changed_.wait(lock, [&slot] { return slot->state != State::Computing; });
			if (slot->state == State::Ready) {
				return slot->result.value;
			}
		}
	}

	// This thread owns the unfinished entry. Every way out below finishes or removes it.
	const auto abandon = [this, &key, &own] {
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			own->state = State::Abandoned;
			entries_.erase(key);
		}
		changed_.notify_all();
	};
	Result<Computed<void>> made = Error::none();
	try {
		made = compute();
	} catch (...) {
		abandon();
		throw;
	}
	if (!made.ok()) {
		abandon();
		return made.error();
	}
	std::shared_ptr<const void> value = made.value().value;
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		uses_.push_front(key);
		entries_.at(key).use = uses_.begin();
		own->result = std::move(made.value());
		own->state = State::Ready;
		bytes_ += own->result.bytes;
		trim();
	}
	changed_.notify_all();
	return value;
}

SharedCache::Entries::iterator SharedCache::drop(Entries::iterator entry)
{
	bytes_ -= entry->second.slot->result.bytes;
	uses_.erase(entry->second.use);
	return entries_.erase(entry);
}

void SharedCache::trim()
{
	while (bytes_ > budget_ && !uses_.empty()) {
		drop(entries_.find(uses_.back()));
	}
}

void SharedCache::purge(const std::string& owner)
{
	const std::lock_guard<std::mutex> lock(mutex_);
	for (auto entry = entries_.begin(); entry != entries_.end();) {
		const bool ready = entry->second.slot->state == State::Ready;
		entry = ready && std::get<0>(entry->first) == owner ? drop(entry) : std::next(entry);
	}
}

void SharedCache::clear()
{
	const std::lock_guard<std::mutex> lock(mutex_);
	while (!uses_.empty()) {
		drop(entries_.find(uses_.back()));
	}
}

void SharedCache::setBudget(std::size_t bytes)
{
	const std::lock_guard<std::mutex> lock(mutex_);
	budget_ = bytes;
	trim();
}

std::size_t SharedCache::bytes() const
{
	const std::lock_guard<std::mutex> lock(mutex_);
	return bytes_;
}

AEGRIP_NAMESPACE_END
