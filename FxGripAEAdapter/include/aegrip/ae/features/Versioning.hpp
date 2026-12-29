// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Versioning.hpp
	@brief Brings the parameters of an old project forward.

	Introduced in AEGrip 0.1.0. The instance state holds the versions an effect was applied with. An effect
	from an older project keeps its old record, or has none and counts as schema 0. The feature migrates it:

	- A move takes the value of a parameter to the parameter that replaces it. The effect declares both, and
	  hides the old one.
	- The author's function changes values any other way.

	Adobe takes a new value only while the user edits. A render of an old project therefore migrates its
	snapshot each time, and the first edit that reaches the effect writes the values and the new record. Until
	then the Effect Controls panel shows the old values.

	A parameter with keyframes cannot move, because Adobe gives an effect no way to write a key. Its move
	stays pending: each render takes the value of its frame from the old parameter, until the user changes
	the new one. A move that starts at a pending one's new parameter waits with it.

	The author's function can use a parameter with keyframes too. Nothing of the project is then brought
	forward. Each render migrates its frame, until a change finds no keyframes there. A parameter that the
	user sets meanwhile keeps the user's value. One that had keyframes in the old project stays in the old
	form, because its keys are.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>

#include <functional>
#include <map>
#include <optional>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The versions an effect was applied with. */
struct StoredVersion {
	unsigned schema{0};  /*!< The version of the parameter set, which the author raises. */
	Version plugin;
	bool operator==(const StoredVersion&) const = default;
};

/*! The parameters that take another one's place after a schema version. */
struct SchemaMoves {
	unsigned fromSchema{0};
	std::map<ParameterId, ParameterId> moves;  /*!< Old parameter → new parameter, of one type. */
};

/*! The values a migration works on: a render's snapshot, or the project's parameters. */
class MigrationValues {
public:
	virtual ~MigrationValues() = default;
	virtual const HostProfile& profile() const = 0;
	virtual ParamValue read(ParameterId id) const = 0;
	virtual Error write(ParameterId id, ParamValue value) = 0;
	/*! The layer's size in the pixels that point values count. */
	virtual Point2D layerSize() const = 0;
	/*! The size of those pixels against full resolution: 0.5 in a half resolution render. */
	virtual Point2D downsample() const { return {1, 1}; }
};

/*! The feature. */
class Versioning final : public EffectFeature {
public:
	/*! Before the features and the effect that read what it moves. */
	static constexpr int kPriority = -19;
	static constexpr std::string_view kStateKey = "aegrip.version";
	static constexpr std::string_view kPendingKey = "aegrip.version.pending";
	static constexpr std::string_view kHeldKey = "aegrip.version.held";

	/*! Changes the values of an effect that was applied with `from`. It runs after the moves, also when
	    only the plug-in version is older. It runs for every render of an old project, on any thread, so
	    it depends on its arguments alone. */
	using Migrate = std::function<Error(const StoredVersion& from, const StoredVersion& to, MigrationValues& values)>;

	explicit Versioning(StoredVersion current, std::vector<SchemaMoves> steps = {}, Migrate migrate = {});

	int priority() const noexcept override { return kPriority; }
	void setup(EffectDescriptor& descriptor) override;
	/*! A parameter that a migration writes notifies, so the user's own edit of it counts. */
	void paramsDeclared(ParamDeclarations& params) override;
	Error paramChanged(ParamChange& change) const override;
	Error controlWrites(ParameterId id, ParamWriter& params) const override;
	Error prepare(PreRender& pre) const override;

	/*! The versions in a state. Schema 0 where the state has none that can be read. */
	static StoredVersion versionIn(const InstanceState& state);
	static Bytes encode(const StoredVersion& version);
	static std::optional<StoredVersion> decode(std::span<const std::uint8_t> bytes);

private:
	using Moves = std::vector<std::pair<ParameterId, ParameterId>>;
	/*! Whether an effect applied with a version has something to bring forward. */
	bool isOld(const StoredVersion& stored) const noexcept;
	/*! The moves an old effect makes, in the order of the schemas. */
	Moves movesFrom(const StoredVersion& stored) const;
	/*! The pending moves of a state, then those its version still has to make. */
	Moves movesOf(const InstanceState& state) const;
	/*! Writes what an old effect needs, beside the parameter the user changes. */
	Error bringForward(ParamWriter& params, ParameterId changed) const;
	Error makeMoves(ParamWriter& params, ParameterId changed, InstanceState& state) const;
	Error runMigration(ParamWriter& params, ParameterId changed, InstanceState& state) const;
	static void keepPending(InstanceState& state, const Moves& pending);

	StoredVersion current_;
	std::vector<SchemaMoves> steps_;
	Migrate migrate_;
};

AEGRIP_NAMESPACE_END
