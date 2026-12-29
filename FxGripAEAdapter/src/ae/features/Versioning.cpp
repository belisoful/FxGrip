// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/Versioning.hpp>

#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/core/Codec.hpp>

#include <algorithm>
#include <cmath>
#include <map>
#include <set>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr std::string_view kMagic = "AEVR";
constexpr std::uint16_t kForm = 1;

using Moves = std::vector<std::pair<ParameterId, ParameterId>>;

/*! The step of Adobe's 16.16 numbers. */
constexpr double kFixedStep = 1.0 / 65536;

/*! Equal within what Adobe's own number forms lose: 32-bit floats, 16.16 points and angles, and 8-bit
    colors. */
bool nearly(double a, double b, double tolerance) noexcept
{
	return std::abs(a - b) <= tolerance;
}

bool holdsItsDefault(const ParamSpec& spec, const ParamValue& value, const MigrationValues& values)
{
	const ParamValue start = spec.initialValue(values.layerSize());
	const Point2D scale = values.downsample();
	// The host rounds the size of a downsampled layer to whole pixels, so a fraction of it is off by up to one.
	const Point2D reach{scale.x < 1 ? 1.0 : 0.01, scale.y < 1 ? 1.0 : 0.01};
	if (spec.type == ParamType::Arbitrary) {
		return spec.arbitrary->equal(value.arbitrary.get(), start.arbitrary.get());
	}
	if (const RGB* a = value.value.tryAs<RGB>()) {
		const RGB b = start.value.as<RGB>();
		return nearly(a->r, b.r, 0.003) && nearly(a->g, b.g, 0.003) && nearly(a->b, b.b, 0.003);
	}
	if (const Point2D* a = value.value.tryAs<Point2D>()) {
		const Point2D b = start.value.as<Point2D>();
		return nearly(a->x, b.x, reach.x) && nearly(a->y, b.y, reach.y);
	}
	if (const Point3D* a = value.value.tryAs<Point3D>()) {
		const Point3D b = start.value.as<Point3D>();
		return nearly(a->x, b.x, reach.x) && nearly(a->y, b.y, reach.y) && nearly(a->z, b.z, reach.y);
	}
	const double b = start.value.toDouble();
	return nearly(value.value.toDouble(), b, spec.type == ParamType::Angle ? kFixedStep : 1e-6 * std::max(1.0, std::abs(b)));
}

Bytes encodeMoves(const Moves& moves)
{
	Bytes out;
	ByteWriter writer(out);
	writer.u32(static_cast<std::uint32_t>(moves.size()));
	for (const auto& [from, to] : moves) {
		writer.u32(from);
		writer.u32(to);
	}
	return out;
}

Moves decodeMoves(const Bytes* bytes)
{
	Moves moves;
	if (bytes == nullptr) {
		return moves;
	}
	ByteReader reader(*bytes);
	std::uint32_t count = 0;
	if (!reader.u32(count)) {
		return moves;
	}
	for (std::uint32_t i = 0; i < count; ++i) {
		std::uint32_t from = 0;
		std::uint32_t to = 0;
		if (!reader.u32(from) || !reader.u32(to)) {
			return moves;
		}
		moves.emplace_back(from, to);
	}
	return moves;
}

/*! What a migration that waits for keyframes keeps: the parameters whose value is the user's own, and those
    that had keyframes in the old project. */
struct Held {
	std::set<ParameterId> own;
	std::set<ParameterId> keyed;
};

constexpr std::uint32_t kOwn = 1;
constexpr std::uint32_t kKeyed = 2;

Bytes encodeHeld(const Held& held)
{
	Moves marks;
	for (const ParameterId id : held.own) {
		marks.emplace_back(id, kOwn);
	}
	for (const ParameterId id : held.keyed) {
		marks.emplace_back(id, kKeyed);
	}
	return encodeMoves(marks);
}

Held decodeHeld(const Bytes* bytes)
{
	Held held;
	for (const auto& [id, mark] : decodeMoves(bytes)) {
		(mark == kOwn ? held.own : held.keyed).insert(id);
	}
	return held;
}

/*! The values of a render. The user's own ones stay as they are. */
class SnapshotValues final : public MigrationValues {
public:
	SnapshotValues(PreRender& pre, std::set<ParameterId> own) : pre_(pre), own_(std::move(own)) {}
	ParamValue read(ParameterId id) const override { return pre_.valueOf(id); }
	Error write(ParameterId id, ParamValue value) override { return own_.count(id) != 0 ? Error::none() : pre_.replaceValue(id, std::move(value)); }
	const HostProfile& profile() const override { return pre_.profile(); }
	Point2D layerSize() const override { return {static_cast<double>(pre_.info().layerWidth), static_cast<double>(pre_.info().layerHeight)}; }
	Point2D downsample() const override { return pre_.info().downsample; }

private:
	PreRender& pre_;
	std::set<ParameterId> own_;
};

/*! The values of the project. The user's own ones stay as they are. A write waits for `commit`, because
    keyframes can turn up in a parameter that the migration uses later. */
class ProjectValues final : public MigrationValues {
public:
	ProjectValues(ParamWriter& params, std::set<ParameterId> own) : params_(params), own_(std::move(own)) {}
	ParamValue read(ParameterId id) const override
	{
		used_.insert(id);
		const auto written = written_.find(id);
		return written == written_.end() ? params_.read(id) : written->second;
	}
	Error write(ParameterId id, ParamValue value) override
	{
		const ParamSpec* spec = params_.table().find(id);
		if (spec == nullptr) {
			return Error::make(ErrorCode::InvalidParameter, "The effect failed.", "a migration writes a parameter that is not declared").with("id", std::to_string(id));
		}
		used_.insert(id);
		if (own_.count(id) != 0) {
			return Error::none();
		}
		if (spec->type != ParamType::Arbitrary) {
			const Result<Value> accepted = spec->accept(value.value);
			if (!accepted.ok()) {
				return accepted.error();
			}
			value.value = accepted.value();
		}
		written_.insert_or_assign(id, std::move(value));
		return Error::none();
	}
	const HostProfile& profile() const override { return params_.profile(); }
	Point2D layerSize() const override { return params_.layerSize(); }

	/*! The parameters that the migration read or wrote. */
	const std::set<ParameterId>& used() const noexcept { return used_; }
	Error commit()
	{
		for (const auto& [id, value] : written_) {
			if (Error error = params_.write(id, value)) {
				return error;
			}
		}
		return Error::none();
	}

private:
	ParamWriter& params_;
	std::set<ParameterId> own_;
	mutable std::set<ParameterId> used_;
	std::map<ParameterId, ParamValue> written_;
};

/*! Whether a parameter has keyframes. A host that does not tell counts as if it had. */
bool hasKeys(const ParamReader& params, ParameterId id)
{
	if (params.table().find(id) == nullptr) {
		return false;
	}
	const Result<std::vector<HostTime>> keys = params.keyTimes(id);
	return !keys.ok() || !keys.value().empty();
}

/*! Whether a parameter that the user just changed is new to the user, so it has no more than the key of
    this change. The keys of an old project still hold old values, and so does a value set beside them. */
bool startsFresh(const ParamReader& params, ParameterId id)
{
	const Result<std::vector<HostTime>> keys = params.keyTimes(id);
	return keys.ok() && keys.value().size() <= 1;
}

/*! Moves a value where the new parameter still has its default. */
Error move(MigrationValues& values, const ParamTable& params, ParameterId from, ParameterId to)
{
	const ParamSpec* target = params.find(to);
	if (params.find(from) == nullptr || target == nullptr || !holdsItsDefault(*target, values.read(to), values)) {
		return Error::none();
	}
	return values.write(to, values.read(from));
}

}  // namespace

Versioning::Versioning(StoredVersion current, std::vector<SchemaMoves> steps, Migrate migrate) : current_(current), steps_(std::move(steps)), migrate_(std::move(migrate))
{
	std::stable_sort(steps_.begin(), steps_.end(), [](const SchemaMoves& a, const SchemaMoves& b) { return a.fromSchema < b.fromSchema; });
}

Bytes Versioning::encode(const StoredVersion& version)
{
	Bytes out;
	ByteWriter writer(out);
	writer.raw(kMagic);
	writer.u16(kForm);
	writer.u32(version.schema);
	writer.u32(version.plugin.major);
	writer.u32(version.plugin.minor);
	writer.u32(version.plugin.patch);
	return out;
}

std::optional<StoredVersion> Versioning::decode(std::span<const std::uint8_t> bytes)
{
	ByteReader reader(bytes);
	std::uint16_t form = 0;
	std::uint32_t schema = 0;
	std::uint32_t major = 0;
	std::uint32_t minor = 0;
	std::uint32_t patch = 0;
	if (!reader.magic(kMagic) || !reader.u16(form) || form != kForm || !reader.u32(schema) || !reader.u32(major) || !reader.u32(minor) || !reader.u32(patch)) {
		return std::nullopt;
	}
	return StoredVersion{schema, {major, minor, patch}};
}

StoredVersion Versioning::versionIn(const InstanceState& state)
{
	const Bytes* bytes = state.find(kStateKey);
	return bytes == nullptr ? StoredVersion{} : decode(*bytes).value_or(StoredVersion{});
}

void Versioning::setup(EffectDescriptor& descriptor)
{
	if (!descriptor.state) {
		descriptor.state.emplace();
	}
	// A new effect starts with this record, so only an old project holds another one.
	descriptor.state->entries.insert_or_assign(std::string(kStateKey), encode(current_));
}

void Versioning::paramsDeclared(ParamDeclarations& params)
{
	std::set<ParameterId> targets;
	for (const SchemaMoves& step : steps_) {
		for (const auto& [from, to] : step.moves) {
			targets.insert(to);
		}
	}
	for (ParamSpec& spec : params.specs()) {
		if (spec.hasValue() && spec.id != kInstanceState.id && (migrate_ || targets.count(spec.id) != 0)) {
			spec.notifies = true;
		}
	}
}

bool Versioning::isOld(const StoredVersion& stored) const noexcept
{
	return stored.schema < current_.schema || (stored.schema == current_.schema && stored.plugin < current_.plugin);
}

Moves Versioning::movesFrom(const StoredVersion& stored) const
{
	Moves moves;
	for (const SchemaMoves& step : steps_) {
		if (step.fromSchema >= stored.schema && step.fromSchema < current_.schema) {
			moves.insert(moves.end(), step.moves.begin(), step.moves.end());
		}
	}
	return moves;
}

Error Versioning::prepare(PreRender& pre) const
{
	const InstanceState state = pre.value(kInstanceState);
	const StoredVersion stored = versionIn(state);
	const bool old = isOld(stored);
	SnapshotValues values(pre, decodeHeld(state.find(kHeldKey)).own);
	for (const auto& [from, to] : movesOf(state)) {
		if (Error error = move(values, pre.snapshot().table(), from, to)) {
			return error;
		}
	}
	return old && migrate_ ? migrate_(stored, current_, values) : Error::none();
}

Moves Versioning::movesOf(const InstanceState& state) const
{
	Moves moves = decodeMoves(state.find(kPendingKey));
	const StoredVersion stored = versionIn(state);
	if (isOld(stored)) {
		const Moves later = movesFrom(stored);
		moves.insert(moves.end(), later.begin(), later.end());
	}
	return moves;
}

Error Versioning::paramChanged(ParamChange& change) const
{
	return bringForward(change, change.changed());
}

Error Versioning::controlWrites(ParameterId id, ParamWriter& params) const
{
	return bringForward(params, id);
}

Error Versioning::bringForward(ParamWriter& params, ParameterId changed) const
{
	const InstanceState before = params.value(kInstanceState);
	const StoredVersion stored = versionIn(before);
	const bool old = isOld(stored);
	// Without a written record a written value would migrate twice.
	if ((!old && before.find(kPendingKey) == nullptr) || !params.profile().supports(Capability::ParameterWrites)) {
		return Error::none();
	}
	InstanceState after = before;
	if (!old) {
		Moves pending = decodeMoves(before.find(kPendingKey));
		std::erase_if(pending, [changed](const auto& move) { return move.second == changed; });
		keepPending(after, pending);
	} else if (Error error = migrate_ ? runMigration(params, changed, after) : makeMoves(params, changed, after)) {
		return error;
	}
	if (old && !isOld(versionIn(after))) {
		systemLog().info("The effect was brought forward from schema " + std::to_string(stored.schema) + " to " + std::to_string(current_.schema));
	}
	return after.entries == before.entries ? Error::none() : params.set(kInstanceState, std::move(after));
}

void Versioning::keepPending(InstanceState& state, const Moves& pending)
{
	if (pending.empty()) {
		state.entries.erase(std::string(kPendingKey));
	} else {
		state.entries.insert_or_assign(std::string(kPendingKey), encodeMoves(pending));
	}
}

Error Versioning::makeMoves(ParamWriter& params, ParameterId changed, InstanceState& state) const
{
	std::set<ParameterId> own = decodeHeld(state.find(kHeldKey)).own;
	own.insert(changed);
	ProjectValues values(params, own);
	Moves pending;
	for (const auto& [from, to] : movesOf(state)) {
		if (own.count(to) != 0) {
			continue;
		}
		// The next parameter of a chain waits with the one before it.
		const ParameterId source = from;
		if (hasKeys(params, source) || std::any_of(pending.begin(), pending.end(), [source](const auto& move) { return move.second == source; })) {
			pending.emplace_back(from, to);
			continue;
		}
		if (Error error = move(values, params.table(), from, to)) {
			return error;
		}
	}
	if (Error error = values.commit()) {
		return error;
	}
	keepPending(state, pending);
	state.entries.erase(std::string(kHeldKey));
	state.entries.insert_or_assign(std::string(kStateKey), encode(current_));
	return Error::none();
}

Error Versioning::runMigration(ParamWriter& params, ParameterId changed, InstanceState& state) const
{
	const Bytes* record = state.find(kHeldKey);
	const bool waited = record != nullptr;
	Held held = decodeHeld(record);
	const Moves moves = movesOf(state);
	const ParamSpec* spec = params.table().find(changed);
	const bool replaces = std::any_of(moves.begin(), moves.end(), [changed](const auto& move) { return move.second == changed; });
	if (spec != nullptr && spec->hasValue() && (replaces || (waited ? held.keyed.count(changed) == 0 : startsFresh(params, changed)))) {
		held.own.insert(changed);
	}
	ProjectValues values(params, held.own);
	for (const auto& [from, to] : moves) {
		if (Error error = move(values, params.table(), from, to)) {
			return error;
		}
	}
	if (Error error = migrate_(versionIn(state), current_, values)) {
		return error;
	}
	std::set<ParameterId> keyed;
	for (const ParameterId id : values.used()) {
		if (held.own.count(id) == 0 && hasKeys(params, id)) {
			keyed.insert(id);
		}
	}
	if (!keyed.empty()) {
		if (!waited) {
			held.keyed = std::move(keyed);
		}
		state.entries.insert_or_assign(std::string(kHeldKey), encodeHeld(held));
		return Error::none();
	}
	if (Error error = values.commit()) {
		return error;
	}
	state.entries.erase(std::string(kPendingKey));
	state.entries.erase(std::string(kHeldKey));
	state.entries.insert_or_assign(std::string(kStateKey), encode(current_));
	return Error::none();
}

AEGRIP_NAMESPACE_END
