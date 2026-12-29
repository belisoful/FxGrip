// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/effect/HostThreading.hpp>

#include <ofxgrip/ofx/effect/HostInstance.hpp>

#include <dispatch/dispatch.h>

#include <algorithm>
#include <exception>
#include <mutex>
#include <thread>

OFXGRIP_NAMESPACE_BEGIN

namespace {

thread_local bool t_spawned = false;

}  // namespace

bool HostThreading::useHostSuite() const
{
	// FxPlug has no thread suite.
	static_cast<void>(suites_);
	static_cast<void>(profile_);
	return false;
}

unsigned HostThreading::cpuCount()
{
	return std::max(1u, std::thread::hardware_concurrency());
}

Error HostThreading::parallelFor(unsigned count, const std::function<void(unsigned index, unsigned count)>& work)
{
	if (count == 0) {
		return Error::none();
	}
	if (count == 1) {
		work(0, 1);
		return Error::none();
	}
	std::mutex mutex;
	std::exception_ptr failure;
	const Phase phase = HostInstance::threadPhase();
	const std::thread::id caller = std::this_thread::get_id();
	const auto run = [&](std::size_t index) {
		const HostInstance::PhaseScope scope(phase);
		const bool spawned = t_spawned;
		t_spawned = spawned || std::this_thread::get_id() != caller;
		try {
			work(static_cast<unsigned>(index), count);
		} catch (...) {
			const std::lock_guard<std::mutex> lock(mutex);
			if (!failure) {
				failure = std::current_exception();
			}
		}
		t_spawned = spawned;
	};
	using Run = decltype(run);
	dispatch_apply_f(count, DISPATCH_APPLY_AUTO, const_cast<void*>(static_cast<const void*>(&run)), [](void* context, std::size_t index) { (*static_cast<const Run*>(context))(index); });
	if (failure) {
		std::rethrow_exception(failure);
	}
	return Error::none();
}

bool HostThreading::isSpawnedThread()
{
	return t_spawned;
}

OFXGRIP_NAMESPACE_END
