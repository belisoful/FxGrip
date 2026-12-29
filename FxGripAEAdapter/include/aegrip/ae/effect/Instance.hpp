// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Instance.hpp
	@brief One applied effect's own data, which Adobe keeps as sequence data.

	Introduced in AEGrip 0.1.0. The host may copy, move, and save sequence data, and After Effects
	gives each render thread a copy (Q-AE-001). An `Instance` is one decoded copy. A hook that may write
	receives `Instance&`, and every other hook receives `const Instance&`. The constant functions are
	safe on several threads at once.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/FlatType.hpp>
#include <aegrip/core/Types.hpp>
#include <aegrip/core/Value.hpp>

#include <atomic>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! An applied effect's identity and the author's data. */
class Instance {
public:
	Instance(Instance&&) = default;
	Instance& operator=(Instance&&) = default;

	/*! A newly applied effect. `type` is null when the effect keeps no data. */
	static Instance create(std::shared_ptr<const FlatType> type);
	/*! An effect from a project, a copy, or a render thread's bytes.

		@discussion This always gives a usable instance. Data this version cannot read stays as it is:
		the author's data starts with its default, `flatten` returns the stored bytes, and the first
		`edit` replaces them. An effect of a newer version therefore survives a visit to an older one.
		That holds for the author's data, and for all of the bytes when their form is damaged or newer.
		The identifier then comes from the bytes, so each command finds the same one. `problem` receives
		the reason for the log. */
	static Instance restore(std::span<const std::uint8_t> bytes, std::shared_ptr<const FlatType> type, Error* problem = nullptr);

	/*! The instance's identifier. The copies of one applied effect share it, and so does a duplicated
	    layer until its first change. */
	const std::string& id() const noexcept { return id_; }
	/*! The version the stored data was written with. Nothing for a new effect or unreadable data. */
	std::optional<std::uint16_t> storedVersion() const noexcept { return storedVersion_; }

	/*! The author's data. The type is the one `EffectDescriptor::sequenceData` declared. Any other type
	    throws. */
	template <FlatValue T>
	const T& data() const
	{
		return *static_cast<const T*>(checked(typeKey<T>()));
	}
	/*! The author's data for writing. After Effects does not undo a change of it (Q-AE-011), so a value
	    the user edits belongs in a parameter. */
	template <FlatValue T>
	T& edit()
	{
		return *static_cast<T*>(editable(typeKey<T>()));
	}

	/*! The bytes the host stores. */
	Bytes flatten() const;
	/*! Whether bytes start as `flatten` writes them, in any version. */
	static bool isFlatForm(std::span<const std::uint8_t> bytes) noexcept;
	/*! The data as it is now, for a render that keeps it while `edit` goes on. */
	std::shared_ptr<const void> share() const;
	/*! The type of the author's data, or null. */
	const std::shared_ptr<const FlatType>& type() const noexcept { return type_; }

	/*! Gives a restored instance an identifier of its own. The framework calls it on the first change by
	    the user, because a duplicated layer starts with its source's identifier. */
	void takeOwnId();
	/*! States that the identifier already belongs to this effect alone, so `takeOwnId` keeps it. The
	    bridge decodes the data for each command and remembers this between them. */
	void confirmId() noexcept { restored_ = false; }
	/*! Whether the identifier belongs to this effect alone. */
	bool ownsId() const noexcept { return !restored_; }

private:
	explicit Instance(std::shared_ptr<const FlatType> type);
	const void* checked(TypeKey key) const;
	void* editable(TypeKey key);

	std::string id_;
	bool restored_{false};
	std::shared_ptr<const FlatType> type_;
	std::shared_ptr<void> data_;
	/*! `share` gave out `data_`, so `edit` copies it first. Atomic, because renders share at once. */
	std::unique_ptr<std::atomic<bool>> shared_{std::make_unique<std::atomic<bool>>(false)};
	std::optional<std::uint16_t> storedVersion_;
	Bytes kept_;                  /*!< The author's stored bytes that this version cannot read. */
	Bytes unread_;                /*!< All of the stored bytes, when this version cannot read their form. */
};

AEGRIP_NAMESPACE_END
