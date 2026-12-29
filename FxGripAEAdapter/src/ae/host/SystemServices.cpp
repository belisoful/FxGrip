// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/host/SystemServices.hpp>

#include <aegrip/core/PathText.hpp>

#include <cstdint>
#include <cstdlib>
#include <system_error>
#include <vector>

#if defined(_WIN32)
#include <windows.h>
#include <shellapi.h>
#else
#include <dlfcn.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <crt_externs.h>
#include <os/log.h>
#else
#include <cstdio>
#endif
#endif

AEGRIP_NAMESPACE_BEGIN

namespace {

namespace fs = std::filesystem;

class SystemLog final : public LogService {
public:
	void log(LogLevel level, std::string_view message) override
	{
		const std::string text(message);
#if defined(__APPLE__)
		static const os_log_t sink = os_log_create("org.belisoful.aegrip", "effect");
		os_log_with_type(sink, level == LogLevel::Error ? OS_LOG_TYPE_ERROR : level == LogLevel::Debug ? OS_LOG_TYPE_DEBUG : OS_LOG_TYPE_DEFAULT, "%{public}s", text.c_str());
#elif defined(_WIN32)
		static_cast<void>(level);
		OutputDebugStringA(("AEGrip: " + text + "\n").c_str());
#else
		static_cast<void>(level);
		std::fprintf(stderr, "AEGrip: %s\n", text.c_str());
#endif
	}
};

/*! The folder an environment variable names, or empty. */
fs::path folderFrom(const char* variable)
{
#if defined(_WIN32)
	// The narrow form loses every character that the system's code page lacks.
	const wchar_t* value = _wgetenv(fs::path(variable).c_str());
#else
	const char* value = std::getenv(variable);
#endif
	return value == nullptr ? fs::path() : fs::path(value);
}

fs::path made(const fs::path& folder)
{
	std::error_code ignored;
	fs::create_directories(folder, ignored);
	return folder;
}

/*! An identifier as the name of a folder. */
std::string folderName(std::string_view id)
{
	std::string name;
	for (const char c : id) {
		const bool plain = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
		name.push_back(plain ? c : '_');
	}
	// These two name another folder.
	return name.empty() || name == "." || name == ".." ? "plugin" : name;
}

struct Roots {
	fs::path cache;
	fs::path support;
	fs::path logs;
};

Roots systemRoots()
{
#if defined(_WIN32)
	const fs::path local = folderFrom("LOCALAPPDATA") / "AEGrip";
	return {local / "Cache", folderFrom("APPDATA") / "AEGrip", local / "Logs"};
#else
	fs::path home = folderFrom("HOME");
	if (home.empty()) {
		home = fs::temp_directory_path();
	}
#if defined(__APPLE__)
	const fs::path library = home / "Library";
	return {library / "Caches" / "AEGrip", library / "Application Support" / "AEGrip", library / "Logs" / "AEGrip"};
#else
	return {home / ".cache" / "aegrip", home / ".local" / "share" / "aegrip", home / ".local" / "state" / "aegrip" / "log"};
#endif
#endif
}

bool startsWith(std::string_view text, std::string_view start) noexcept
{
	return text.substr(0, start.size()) == start;
}

/*! Hands a link or a path to the system. It is one argument of a program and never passes a shell. */
bool launch(const fs::path& target, bool shows)
{
#if defined(_WIN32)
	const std::wstring& wide = target.native();
	const std::wstring select = L"/select,\"" + wide + L"\"";
	const HINSTANCE result = shows ? ShellExecuteW(nullptr, L"open", L"explorer.exe", select.c_str(), nullptr, SW_SHOWNORMAL)
	                               : ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
	return reinterpret_cast<std::intptr_t>(result) > 32;
#else
#if defined(__APPLE__)
	std::vector<std::string> arguments{"/usr/bin/open"};
	if (shows) {
		arguments.emplace_back("-R");
	}
	char** environment = *_NSGetEnviron();
#else
	static_cast<void>(shows);
	std::vector<std::string> arguments{"xdg-open"};
	char** environment = environ;
#endif
	arguments.push_back(target.native());
	std::vector<char*> argv;
	for (std::string& argument : arguments) {
		argv.push_back(argument.data());
	}
	argv.push_back(nullptr);
	pid_t child = 0;
	if (posix_spawnp(&child, argv.front(), nullptr, nullptr, argv.data(), environment) != 0) {
		return false;
	}
	int status = 0;
	return waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0;
#endif
}

}  // namespace

LogService& systemLog() noexcept
{
	static SystemLog log;
	return log;
}

SystemPaths::SystemPaths(std::string_view pluginId)
{
	const Roots system = systemRoots();
	const auto root = [](const char* variable, const fs::path& usual) {
		const fs::path named = folderFrom(variable);
		return named.empty() ? usual : named;
	};
	const std::string name = folderName(pluginId);
	cache_ = root("AEGRIP_CACHE_DIR", system.cache) / name;
	support_ = root("AEGRIP_SUPPORT_DIR", system.support) / name;
	logs_ = root("AEGRIP_LOG_DIR", system.logs);
}

fs::path SystemPaths::cacheDirectory()
{
	return made(cache_);
}

fs::path SystemPaths::userSupportDirectory()
{
	return made(support_);
}

fs::path SystemPaths::logDirectory()
{
	return made(logs_);
}

bool SystemPaths::openUrl(std::string_view url)
{
	const bool known = startsWith(url, "https://") || startsWith(url, "http://") || startsWith(url, "mailto:");
	return known && launch(pathFromText(url), false);
}

bool SystemPaths::reveal(const fs::path& path)
{
	std::error_code ignored;
	return fs::exists(path, ignored) && launch(path, true);
}

fs::path pluginFileOf(const void* address)
{
#if defined(_WIN32)
	HMODULE module = nullptr;
	if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, static_cast<LPCWSTR>(address), &module) == 0) {
		return {};
	}
	std::wstring name(32768, L'\0');
	name.resize(GetModuleFileNameW(module, name.data(), static_cast<DWORD>(name.size())));
	return fs::path(name);
#else
	Dl_info info{};
	if (dladdr(address, &info) == 0 || info.dli_fname == nullptr) {
		return {};
	}
	const fs::path file(info.dli_fname);
	for (fs::path folder = file; folder.has_relative_path(); folder = folder.parent_path()) {
		if (folder.extension() == ".plugin") {
			return folder;
		}
	}
	return file;
#endif
}

fs::path resourceBundleOf(const fs::path& pluginFile)
{
	if (pluginFile.extension() != ".aex") {
		return pluginFile;
	}
	const fs::path beside = fs::path(pluginFile).replace_extension(".plugin");
	std::error_code ignored;
	return fs::is_directory(beside, ignored) ? beside : pluginFile;
}

AEGRIP_NAMESPACE_END
