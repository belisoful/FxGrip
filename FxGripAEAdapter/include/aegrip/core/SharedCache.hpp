// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SharedCache.hpp
	@brief Computed results that several render threads share.

	Introduced in AEGrip 0.1.0. An entry's key names its owner, its type, and the digest of the inputs
	it was computed from. A stored result is therefore correct for whoever asks with the same key. A
	thread that asks while another one computes waits for that result. The cache drops the entries used
	least recently when it passes its budget. A result in use stays alive until its last user releases
	it.
*/
#pragma once

#include <aegrip/core/Digest.hpp>
#include <aegrip/core/Error.hpp>
#include <aegrip/core/FlatType.hpp>
#include <aegrip/core/Types.hpp>

#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <list>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <tuple>

AEGRIP_NAMESPACE_BEGIN

/*! A computed result and the memory it holds. */
template <typename T>
struct Computed {
	std::shared_ptr<const T> value;
	std::size_t bytes{0};
};

/*! The cache. Every function is safe on any thread. */
class SharedCache {
public:
	explicit SharedCache(std::size_t budget = std::size_t{256} << 20) : budget_(budget) {}
	SharedCache(const SharedCache&) = delete;
	SharedCache& operator=(const SharedCache&) = delete;

	/*! The result for a key, computed by `compute` when the cache holds none.

		@discussion No lock is held while `compute` runs. It must not ask the cache for the same key. An
		error or an exception reaches only the thread that computed. A thread that waited then computes
		for itself, so one cancelled render does not cancel another. */
	template <typename T>
	Result<std::shared_ptr<const T>> get(const std::string& owner, const Sha256Digest& inputs, const std::function<Result<Computed<T>>()>& compute)
	{
		Result<std::shared_ptr<const void>> found = find(Key{owner, typeKey<T>(), inputs}, [&compute]() -> Result<Computed<void>> {
			Result<Computed<T>> made = compute();
			if (!made.ok()) {
				return made.error();
			}
			return Computed<void>{made.value().value, made.value().bytes};
		});
		if (!found.ok()) {
			return found.error();
		}
		return std::static_pointer_cast<const T>(found.value());
	}

	/*! Drops the finished entries of an owner. */
	void purge(const std::string& owner);
	/*! Drops every finished entry. */
	void clear();
	/*! Changes the budget in bytes and drops what no longer fits. */
	void setBudget(std::size_t bytes);
	/*! The memory of the finished entries, as their computations stated it. */
	std::size_t bytes() const;

private:
	using Key = std::tuple<std::string, TypeKey, Sha256Digest>;
	enum class State : std::uint8_t { Computing, Ready, Abandoned };
	/*! A computation. The threads that wait hold it, so they get a result the cache has no room for. */
	struct Slot {
		State state{State::Computing};
		Computed<void> result;
	};
	struct Entry {
		std::shared_ptr<Slot> slot;
		std::list<Key>::iterator use;  /*!< Its place in `uses_`, once ready. */
	};
	using Entries = std::map<Key, Entry>;

	Result<std::shared_ptr<const void>> find(const Key& key, const std::function<Result<Computed<void>>()>& compute);
	Entries::iterator drop(Entries::iterator entry);
	void trim();

	mutable std::mutex mutex_;
	std::condition_variable changed_;
	Entries entries_;
	std::list<Key> uses_;  /*!< Finished entries, the one used last at the front. */
	std::size_t bytes_{0};
	std::size_t budget_;
};

AEGRIP_NAMESPACE_END
