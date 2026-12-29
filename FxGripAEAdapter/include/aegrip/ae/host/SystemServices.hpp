// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SystemServices.hpp
	@brief The system's log, an effect's folders, and its bundle.

	Introduced in AEGrip 0.1.0. Neither host gives an effect a log or a folder, so these come from the
	operating system.
*/
#pragma once

#include <aegrip/core/Services.hpp>
#include <aegrip/core/Types.hpp>

#include <filesystem>
#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The system's log. Any thread. */
LogService& systemLog() noexcept;

/*! The folders of a plug-in, by its identifier. Each folder is made when it is asked for.

	@discussion On the Mac they are `~/Library/Caches/AEGrip/<id>`,
	`~/Library/Application Support/AEGrip/<id>`, and `~/Library/Logs/AEGrip`. On Windows they are
	`%LOCALAPPDATA%\AEGrip\Cache\<id>`, `%APPDATA%\AEGrip\<id>`, and `%LOCALAPPDATA%\AEGrip\Logs`. The
	environment variables `AEGRIP_CACHE_DIR`, `AEGRIP_SUPPORT_DIR`, and `AEGRIP_LOG_DIR` replace the roots
	for tests and tools. The constructor reads them, and nothing reads them at render time. */
class SystemPaths final : public PathService {
public:
	explicit SystemPaths(std::string_view pluginId);
	std::filesystem::path cacheDirectory() override;
	std::filesystem::path userSupportDirectory() override;
	std::filesystem::path logDirectory() override;
	/*! Opens an `http`, `https`, or `mailto` link in the user's browser or mail program. Any other link
	    is refused. */
	bool openUrl(std::string_view url) override;
	/*! Shows a file or a folder in the Finder or the Explorer. */
	bool reveal(const std::filesystem::path& path) override;

private:
	std::filesystem::path cache_;
	std::filesystem::path support_;
	std::filesystem::path logs_;
};

/*! The plug-in that holds an address of code or data: the `.plugin` bundle on the Mac, the `.aex` file on
    Windows. Empty when the system does not tell. */
std::filesystem::path pluginFileOf(const void* address);

/*! The folder that holds `Contents/Resources` for a plug-in's file.

	@discussion On the Mac it is the bundle itself. A `.aex` is one file. Its texts and presets lie beside it, in a
	folder of the same name that ends in `.plugin` and has the layout of the Mac's bundle. Without that
	folder the answer is the file. */
std::filesystem::path resourceBundleOf(const std::filesystem::path& pluginFile);

AEGRIP_NAMESPACE_END
