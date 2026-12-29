/*!
	@file       FxGripRealityKitLayerPlaneTests.swift
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-10
	@header     FxGripRealityKitLayerPlaneTests
	@abstract   Unit tests for the source layer plane, the layer transform, and the error descriptions.
	@discussion Introduced in FxGrip 0.1.0. The layer plane is built only when the host supplies a
	            source tile. FxPlug ships no binary, so FxImageTile did not exist in the test process
	            and this path never ran; the FxPlugStub test framework supplies the class, and these
	            tests drive the frame with a real IOSurface-backed tile. The remaining cases cover the
	            plane factory directly and the localized description of each engine error.
*/

import CoreMedia
import CoreVideo
import FxGrip
import FxPlugStub
import Metal
import RealityKit
import XCTest
import simd

@testable import FxGripRealityKit

/// Runs `body` on the main actor and waits, the way the shipped driver does. The host calls a render
/// from a background thread, so a test double must make the same hop.
private func runOnMainActor<T>(_ body: @MainActor () throws -> T) rethrows -> T {
	if Thread.isMainThread {
		return try MainActor.assumeIsolated(body)
	}
	return try DispatchQueue.main.sync {
		try MainActor.assumeIsolated(body)
	}
}

/// Adds a green square to the frame, 16 units wide and 24 units above the center of the view, and a
/// wider red one behind it.
private final class SquareEffect: FxGripRealityKitEffect {

	override func updateSceneContents(_ renderer: RealityRenderer,
									  root: Entity,
									  camera: Entity,
									  from coder: NSCoder,
									  at renderTime: CMTime,
									  cameraMotion: FxGripCameraMotion) {
		let square = ModelEntity(mesh: .generatePlane(width: 16.0, height: 16.0),
								 materials: [UnlitMaterial(color: NSColor(srgbRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0))])
		square.position = SIMD3<Float>(0.0, 24.0, 0.0)
		root.addChild(square)
		let behind = ModelEntity(mesh: .generatePlane(width: 40.0, height: 16.0),
								 materials: [UnlitMaterial(color: NSColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0))])
		behind.position = SIMD3<Float>(0.0, 24.0, -2.0)
		root.addChild(behind)
	}
}

/// Records what the layer hook receives.
private final class LayerContentsEffect: FxGripRealityKitEffect {
	var received: (position: SIMD3<Float>, size: CGSize)?

	override func updateLayerContents(_ layer: Entity, size: CGSize, from coder: NSCoder, at renderTime: CMTime) {
		received = (layer.position(relativeTo: nil), size)
	}
}

final class FxGripRealityKitLayerPlaneTests: XCTestCase {

	// MARK: - Helpers

	private func metalDevice() throws -> any MTLDevice {
		guard let device = MTLCreateSystemDefaultDevice() else {
			throw XCTSkip("No Metal device available")
		}
		return device
	}

	private func makeTexture(_ device: any MTLDevice, size: Int = 64) throws -> any MTLTexture {
		let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
																  width: size,
																  height: size,
																  mipmapped: false)
		descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
		descriptor.storageMode = .shared
		return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
	}

	/// A tile backed by a real IOSurface on the given device, the shape the host hands the effect.
	private func makeSourceTile(_ device: any MTLDevice, size: Int32 = 32) throws -> FxImageTile {
		let bounds = FxRect(left: 0, bottom: 0, right: size, top: size)
		return try XCTUnwrap(FxImageTile.stubTile(withPixelBounds: bounds,
												  pixelFormat: OSType(kCVPixelFormatType_64RGBAHalf),
												  device: device))
	}

	private func emptyDecoder() throws -> NSCoder {
		let archiver = NSKeyedArchiver(requiringSecureCoding: false)
		archiver.finishEncoding()
		let decoder = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
		decoder.requiresSecureCoding = false
		return decoder
	}

	/// A decoder carrying a model matrix, which the effect reads as the layer transform.
	private func decoderCarryingLayerTransform() throws -> NSCoder {
		let archiver = NSKeyedArchiver(requiringSecureCoding: false)
		var stored: Matrix44Data = ((2.0, 0.0, 0.0, 5.0),
									(0.0, 3.0, 0.0, 7.0),
									(0.0, 0.0, 1.0, 0.0),
									(0.0, 0.0, 0.0, 1.0))
		archiver.encodeMatrix44Data(&stored,
									forKey: FxGrip3DCoderCurrentTimeKey + FxGrip3DCoderModelMatrixKey)
		archiver.finishEncoding()
		let decoder = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
		decoder.requiresSecureCoding = false
		return decoder
	}

	private func renderOffMain(_ effect: FxGripRealityKitEffect,
							   coder: NSCoder,
							   sourceTile: FxImageTile? = nil,
							   into texture: any MTLTexture,
							   at renderTime: CMTime = CMTime.zero) throws {
		var thrown: Error?
		let finished = expectation(description: "render finished")
		DispatchQueue.global().async {
			do {
				try effect.renderScene(from: coder, sourceTile: sourceTile, to: texture, at: renderTime)
			} catch {
				thrown = error
			}
			finished.fulfill()
		}
		wait(for: [finished], timeout: 120.0)
		if let thrown {
			throw thrown
		}
	}

	private func layerPlane(in root: Entity?) -> Entity? {
		root?.children.first { $0.name == FxGripRealityKitEntityName.layerPlane }
	}

	// MARK: - Contents placed by the picture

	/// The layer hook gets an entity at the picture's center, with the layer's scale, and the
	/// picture's size. Without a source it does not run.
	func testTheLayerHookGetsThePicturesCenterAndSize() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(LayerContentsEffect(apiManager: nil))

		try renderOffMain(effect, coder: try decoderCarryingLayerTransform(), into: try makeTexture(device))
		XCTAssertNil(effect.received)

		try renderOffMain(effect, coder: try decoderCarryingLayerTransform(), sourceTile: try makeSourceTile(device), into: try makeTexture(device))
		let received = try XCTUnwrap(effect.received)
		XCTAssertEqual(received.size, CGSize(width: 32.0, height: 32.0))
		XCTAssertEqual(received.position.x, 5.0 + 2.0 * 16.0, accuracy: 1e-4)
		XCTAssertEqual(received.position.y, 7.0 + 3.0 * 16.0, accuracy: 1e-4)
	}

	// MARK: - The frame's layer plane

	/// A frame built without a source tile carries no layer plane.
	func testAFrameWithoutASourceTileHasNoLayerPlane() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend

		try renderOffMain(effect, coder: try emptyDecoder(), into: try makeTexture(device))

		XCTAssertEqual(backend.renderCount, 1)
		XCTAssertNil(layerPlane(in: backend.root))
	}

	/// A source tile becomes an unlit plane of the tile's own size, hanging off the frame root.
	func testASourceTileBecomesTheLayerPlane() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend
		let tile = try makeSourceTile(device)

		try renderOffMain(effect, coder: try emptyDecoder(), sourceTile: tile, into: try makeTexture(device))

		let plane = try XCTUnwrap(layerPlane(in: backend.root), "the source tile builds a layer plane")
		XCTAssertTrue(plane.parent === backend.root)
		let bounds = try XCTUnwrap(plane as? ModelEntity).model?.mesh.bounds
		XCTAssertEqual(bounds?.min, SIMD3<Float>(0.0, 0.0, 0.0))
		XCTAssertEqual(bounds?.max, SIMD3<Float>(32.0, 32.0, 0.0))
		XCTAssertFalse(tile.stubRequestedDevices.isEmpty, "the plane reads the tile's Metal texture")
	}

	/// With no layer transform in the coder, the plane keeps the identity transform.
	func testTheLayerPlaneWithoutATransformStaysAtTheIdentity() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend

		try renderOffMain(effect, coder: try emptyDecoder(),
						  sourceTile: try makeSourceTile(device), into: try makeTexture(device))

		let plane = try XCTUnwrap(layerPlane(in: backend.root))
		XCTAssertEqual(plane.transform.matrix, matrix_identity_float4x4)
	}

	/// The host's model matrix reaches the plane as its transform, transposed into simd's columns.
	func testTheLayerPlaneTakesTheHostLayerTransform() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend

		try renderOffMain(effect, coder: try decoderCarryingLayerTransform(),
						  sourceTile: try makeSourceTile(device), into: try makeTexture(device))

		let plane = try XCTUnwrap(layerPlane(in: backend.root))
		let matrix = plane.transform.matrix
		XCTAssertEqual(matrix.columns.0.x, 2.0, accuracy: 1e-6)
		XCTAssertEqual(matrix.columns.1.y, 3.0, accuracy: 1e-6)

		// The host stores row-major with translation in row 3; simd puts it in column 3.
		XCTAssertEqual(matrix.columns.3.x, 5.0, accuracy: 1e-6)
		XCTAssertEqual(matrix.columns.3.y, 7.0, accuracy: 1e-6)
	}

	/// A tile whose texture cannot be reached leaves the frame without a plane and still renders.
	func testATileWithNoTextureLeavesTheFrameWithoutAPlane() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend
		let tile = FxImageTile.stubTile(withPixelBounds: FxRect(left: 0, bottom: 0, right: 32, top: 32))
		tile.stubTextureProvider = { _ in nil }

		try renderOffMain(effect, coder: try emptyDecoder(), sourceTile: tile, into: try makeTexture(device))

		XCTAssertEqual(backend.renderCount, 1, "the frame still renders")
		XCTAssertNil(layerPlane(in: backend.root))
	}

	/// Each render rebuilds the plane rather than reusing the entity from the render before it.
	func testEachRenderBuildsAFreshLayerPlane() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend
		let tile = try makeSourceTile(device)
		let texture = try makeTexture(device)

		try renderOffMain(effect, coder: try emptyDecoder(), sourceTile: tile, into: texture)
		let first = try XCTUnwrap(layerPlane(in: backend.root))
		try renderOffMain(effect, coder: try emptyDecoder(), sourceTile: tile, into: texture)
		let second = try XCTUnwrap(layerPlane(in: backend.root))

		XCTAssertEqual(backend.renderCount, 2)
		XCTAssertFalse(first === second)
	}

	// MARK: - The rendered pixels

	/// A camera that looks straight at the layer from the distance where one project pixel covers
	/// one texel, as Motion's default camera does.
	private func straightCamera(layerX: Double = 0.0, layerY: Double = 0.0) throws -> NSCoder {
		return try straightCamera(layer: ((1.0, 0.0, 0.0, layerX), (0.0, 1.0, 0.0, layerY), (0.0, 0.0, 1.0, 0.0), (0.0, 0.0, 0.0, 1.0)))
	}

	private func straightCamera(layer: Matrix44Data) throws -> NSCoder {
		let scale = 2.4142
		let archiver = NSKeyedArchiver(requiringSecureCoding: false)
		var model = layer
		var view: Matrix44Data = ((1.0, 0.0, 0.0, 0.0), (0.0, 1.0, 0.0, 0.0), (0.0, 0.0, 1.0, -32.0 * scale), (0.0, 0.0, 0.0, 1.0))
		var projection: Matrix44Data = ((scale, 0.0, 0.0, 0.0), (0.0, scale, 0.0, 0.0), (0.0, 0.0, -1.001001, -1.001001), (0.0, 0.0, -1.0, 0.0))
		archiver.encodeMatrix44Data(&model, forKey: FxGrip3DCoderCurrentTimeKey + FxGrip3DCoderModelMatrixKey)
		archiver.encodeMatrix44Data(&view, forKey: FxGrip3DCoderCurrentTimeKey + FxGrip3DCoderViewMatrixKey)
		archiver.encodeMatrix44Data(&projection, forKey: FxGrip3DCoderCurrentTimeKey + FxGrip3DCoderProjectionMatrixKey)
		archiver.finishEncoding()
		let decoder = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
		decoder.requiresSecureCoding = false
		return decoder
	}

	private func hostMatrix(_ data: Matrix44Data) -> FxMatrix44? {
		var data = data
		return withUnsafeMutablePointer(to: &data) { matrix in
			matrix.withMemoryRebound(to: (Double, Double, Double, Double).self, capacity: 4) { FxMatrix44(matrix44Data: $0) }
		}
	}

	private func makeCenteredTile(_ device: any MTLDevice) throws -> FxImageTile {
		return try XCTUnwrap(FxImageTile.stubTile(withPixelBounds: FxRect(left: -32, bottom: -32, right: 32, top: 32),
												  pixelFormat: OSType(kCVPixelFormatType_64RGBAHalf),
												  device: device))
	}

	/// Four quarters: red, green, blue and white in texture order.
	private func fillQuarters(_ texture: any MTLTexture) {
		for row in 0 ..< 64 {
			for column in 0 ..< 64 {
				let quarter = (row / 32) * 2 + column / 32
				var texel = SIMD4<UInt16>(0, 0, 0, 0x3C00)
				texel.x = quarter == 0 || quarter == 3 ? 0x3C00 : 0
				texel.y = quarter == 1 || quarter == 3 ? 0x3C00 : 0
				texel.z = quarter >= 2 ? 0x3C00 : 0
				texture.replace(region: MTLRegionMake2D(column, row, 1, 1), mipmapLevel: 0, withBytes: &texel, bytesPerRow: 8)
			}
		}
	}

	private func bytes(_ texture: any MTLTexture, _ column: Int, _ row: Int) -> SIMD4<Int> {
		var texel = SIMD4<UInt8>()
		texture.getBytes(&texel, bytesPerRow: 4, from: MTLRegionMake2D(column, row, 1, 1), mipmapLevel: 0)
		return SIMD4<Int>(truncatingIfNeeded: texel)
	}

	private func assertQuarter(_ texture: any MTLTexture, _ column: Int, _ row: Int, _ expected: SIMD4<Int>, line: UInt = #line) {
		let texel = bytes(texture, column, row)
		let difference = texel &- expected
		XCTAssertLessThanOrEqual((0 ..< 4).map { abs(difference[$0]) }.max() ?? 255, 3, "column \(column) row \(row) holds \(texel)", line: line)
	}

	/// A square above the view's center lands in the rows the host stores for the top, the last ones.
	func testContentAboveTheCenterLandsInTheHostsTopRows() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(SquareEffect(apiManager: nil))
		let texture = try makeTexture(device)

		try renderOffMain(effect, coder: try straightCamera(), into: texture)

		XCTAssertGreaterThan(bytes(texture, 32, 55).y, 200)
		XCTAssertEqual(bytes(texture, 32, 8).y, 0)
		XCTAssertLessThan(bytes(texture, 32, 55).x, 60, "the nearer square covers the farther one")
		XCTAssertGreaterThan(bytes(texture, 18, 55).x, 200, "which shows beside it")
	}

	/// Contents the frame draws over keep their own row order.
	func testContentsTheFrameDrawsOverStayInPlace() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(SquareEffect(apiManager: nil))
		let backend = FxGripRealityKitMetalBackend()
		backend.preservesDestinationContents = true
		effect.realityBackend = backend
		let texture = try makeTexture(device)
		var red = [SIMD4<UInt8>](repeating: SIMD4(255, 0, 0, 255), count: 64 * 32)
		texture.replace(region: MTLRegionMake2D(0, 0, 64, 32), mipmapLevel: 0, withBytes: &red, bytesPerRow: 64 * 4)
		var blue = [SIMD4<UInt8>](repeating: SIMD4(0, 0, 255, 255), count: 64 * 32)
		texture.replace(region: MTLRegionMake2D(0, 32, 64, 32), mipmapLevel: 0, withBytes: &blue, bytesPerRow: 64 * 4)

		try renderOffMain(effect, coder: try straightCamera(), into: texture)

		assertQuarter(texture, 4, 4, SIMD4(255, 0, 0, 255))
		assertQuarter(texture, 4, 60, SIMD4(0, 0, 255, 255))
		XCTAssertGreaterThan(bytes(texture, 32, 55).y, 200)
	}

	/// The plane covers the clip's own pixels: seen straight on, the clip comes back unchanged.
	func testTheLayerPlaneSeenStraightOnReturnsTheClip() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let source = try makeCenteredTile(device)
		fillQuarters(try XCTUnwrap(source.metalTexture(for: device)))
		let texture = try makeTexture(device)

		try renderOffMain(effect, coder: try straightCamera(), sourceTile: source, into: texture)

		for (column, row, expected) in [(2, 2, SIMD4(255, 0, 0, 255)), (29, 29, SIMD4(255, 0, 0, 255)),
										(34, 29, SIMD4(0, 255, 0, 255)), (61, 2, SIMD4(0, 255, 0, 255)),
										(29, 34, SIMD4(0, 0, 255, 255)), (2, 61, SIMD4(0, 0, 255, 255)),
										(34, 34, SIMD4(255, 255, 255, 255)), (61, 61, SIMD4(255, 255, 255, 255))] {
			assertQuarter(texture, column, row, expected)
		}
	}

	/// A layer moved right and up moves the clip right and up, and the uncovered part stays clear.
	func testAMovedLayerMovesTheClip() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let source = try makeCenteredTile(device)
		fillQuarters(try XCTUnwrap(source.metalTexture(for: device)))
		let texture = try makeTexture(device)

		try renderOffMain(effect, coder: try straightCamera(layerX: 16.0, layerY: 16.0), sourceTile: source, into: texture)

		assertQuarter(texture, 20, 20, SIMD4(255, 0, 0, 255))
		assertQuarter(texture, 60, 60, SIMD4(255, 255, 255, 255))
		assertQuarter(texture, 8, 40, SIMD4(0, 0, 0, 0))
		assertQuarter(texture, 40, 8, SIMD4(0, 0, 0, 0))
	}

	/// A clip the host has already placed in perspective comes back on its own pixels.
	func testAClipTheHostHasPlacedKeepsItsPixels() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let turn = 0.5, tilt = 0.2, scale = 2.4142
		let layer: Matrix44Data = ((cos(turn), sin(turn) * sin(tilt), sin(turn) * cos(tilt), 4.0),
								   (0.0, cos(tilt), -sin(tilt), -3.0),
								   (-sin(turn), cos(turn) * sin(tilt), cos(turn) * cos(tilt), -6.0),
								   (0.0, 0.0, 0.0, 1.0))
		// The camera looks along -z from 32 * scale, and the frame is 64 pixels wide with its corner at (0, 0).
		let distance = (-layer.2.0, -layer.2.1, 32.0 * scale - layer.2.3)
		let half = 32.0 * scale
		let transform: Matrix44Data = ((half * layer.0.0 + 32.0 * distance.0, half * layer.0.1 + 32.0 * distance.1, 0.0, half * layer.0.3 + 32.0 * distance.2),
									   (half * layer.1.0 + 32.0 * distance.0, half * layer.1.1 + 32.0 * distance.1, 0.0, half * layer.1.3 + 32.0 * distance.2),
									   (0.0, 0.0, 0.0, 0.0),
									   (distance.0, distance.1, 0.0, distance.2))
		let source = try XCTUnwrap(FxImageTile.stubTile(withPixelBounds: FxRect(left: 0, bottom: 0, right: 64, top: 64),
														pixelFormat: OSType(kCVPixelFormatType_64RGBAHalf),
														device: device))
		fillQuarters(try XCTUnwrap(source.metalTexture(for: device)))
		var downward = transform // Final Cut Pro counts the pixel rows down from the top of the picture and stores the top one first
		downward.1 = (64.0 * transform.3.0 - transform.1.0, 64.0 * transform.3.1 - transform.1.1, 0.0, 64.0 * transform.3.3 - transform.1.3)

		for (reported, topRowFirst) in [(transform, false), (downward, false), (transform, true), (downward, true)] {
			source.pixelTransform = hostMatrix(reported)
			source.imageOrigin = FxImageOrigin(topRowFirst ? kFxImageOrigin_TOP_LEFT : kFxImageOrigin_BOTTOM_LEFT)
			let texture = try makeTexture(device)

			try renderOffMain(effect, coder: try straightCamera(layer: layer), sourceTile: source, into: texture)

			for (column, row, expected) in [(2, 2, SIMD4(255, 0, 0, 255)), (31, 31, SIMD4(255, 0, 0, 255)),
											(32, 31, SIMD4(0, 255, 0, 255)), (61, 2, SIMD4(0, 255, 0, 255)),
											(31, 32, SIMD4(0, 0, 255, 255)), (2, 61, SIMD4(0, 0, 255, 255)),
											(32, 32, SIMD4(255, 255, 255, 255)), (61, 61, SIMD4(255, 255, 255, 255))] {
				// The render leaves the bottom row first, whatever the clip's order.
				assertQuarter(texture, column, topRowFirst ? 63 - row : row, expected)
			}
		}
	}

	/// Final Cut Pro flattens the depth of a layer it does not place in 3D, and the clip still comes back unchanged.
	func testAFlattenedLayerReturnsTheClip() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let source = try makeCenteredTile(device)
		fillQuarters(try XCTUnwrap(source.metalTexture(for: device)))
		let texture = try makeTexture(device)

		try renderOffMain(effect,
						  coder: try straightCamera(layer: ((1.0, 0.0, 0.0, 0.0), (0.0, 1.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0), (0.0, 0.0, -0.00064721, 1.0))),
						  sourceTile: source, into: texture)

		assertQuarter(texture, 2, 2, SIMD4(255, 0, 0, 255))
		assertQuarter(texture, 61, 2, SIMD4(0, 255, 0, 255))
		assertQuarter(texture, 2, 61, SIMD4(0, 0, 255, 255))
		assertQuarter(texture, 61, 61, SIMD4(255, 255, 255, 255))
	}

	/// A layer turned half around shows the clip mirrored, not nothing.
	func testALayerTurnedAroundShowsTheClipFromBehind() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let source = try makeCenteredTile(device)
		fillQuarters(try XCTUnwrap(source.metalTexture(for: device)))
		let texture = try makeTexture(device)

		try renderOffMain(effect,
						  coder: try straightCamera(layer: ((-1.0, 0.0, 0.0, 0.0), (0.0, 1.0, 0.0, 0.0), (0.0, 0.0, -1.0, 0.0), (0.0, 0.0, 0.0, 1.0))),
						  sourceTile: source, into: texture)

		assertQuarter(texture, 61, 2, SIMD4(255, 0, 0, 255))
		assertQuarter(texture, 2, 2, SIMD4(0, 255, 0, 255))
		assertQuarter(texture, 61, 61, SIMD4(0, 0, 255, 255))
		assertQuarter(texture, 2, 61, SIMD4(255, 255, 255, 255))
	}

	/// A layer seen edge-on shows nothing, so it gets no plane.
	func testALayerSeenEdgeOnGetsNoPlane() throws {
		let device = try metalDevice()
		let effect = try XCTUnwrap(FxGripRealityKitEffect(apiManager: nil))
		let backend = LayerPlaneCapturingBackend()
		effect.realityBackend = backend
		let source = try makeCenteredTile(device)
		source.pixelTransform = hostMatrix(((1.0, 0.0, 0.0, 0.0), (1.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 1.0)))

		try renderOffMain(effect, coder: try straightCamera(), sourceTile: source, into: try makeTexture(device))

		XCTAssertNotNil(backend.root)
		XCTAssertNil(layerPlane(in: backend.root))
	}

	// MARK: - The plane factory

	/// fxgLayerPlane names the plane, carries one material, and applies a transform when given one.
	func testTheLayerPlaneFactoryAppliesItsTransform() throws {
		let device = try metalDevice()
		let resource = try runOnMainActor { try TextureResource(image: try self.makeCGImage(), options: .init(semantic: .color)) }
		var transform = matrix_identity_float4x4
		transform.columns.3 = SIMD4<Float>(1.0, 2.0, 3.0, 1.0)

		let plane = try runOnMainActor { try Entity.fxgLayerPlane(texture: resource, transform: transform) }
		let untransformed = try runOnMainActor { try Entity.fxgLayerPlane(texture: resource, transform: nil) }

		XCTAssertEqual(plane.name, FxGripRealityKitEntityName.layerPlane)
		XCTAssertEqual(plane.model?.materials.count, 1)
		XCTAssertEqual(plane.transform.matrix.columns.3, SIMD4<Float>(1.0, 2.0, 3.0, 1.0))
		XCTAssertEqual(untransformed.transform.matrix, matrix_identity_float4x4)
	}

	private func makeCGImage(size: Int = 4) throws -> CGImage {
		let space = CGColorSpaceCreateDeviceRGB()
		let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size,
											  bitsPerComponent: 8, bytesPerRow: size * 4,
											  space: space,
											  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		context.setFillColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
		context.fill(CGRect(x: 0, y: 0, width: size, height: size))
		return try XCTUnwrap(context.makeImage())
	}

	// MARK: - Error descriptions

	/// Every engine error describes itself, naming the values it carries.
	func testEveryErrorDescribesItself() throws {
		let unavailable = FxGripRealityKitError.rendererUnavailable("no device")
		let mismatch = FxGripRealityKitError.deviceMismatch(expected: "Apple M1", found: "Radeon")
		let missingCamera = FxGripRealityKitError.missingCamera
		let failed = FxGripRealityKitError.renderFailed("timed out")

		XCTAssertEqual(unavailable.errorDescription,
					   "the RealityKit renderer is unavailable: no device")
		XCTAssertEqual(mismatch.errorDescription,
					   "the destination tile is on Metal device Radeon, and the RealityKit renderer draws on Apple M1")
		XCTAssertEqual(missingCamera.errorDescription, "the frame set no active camera")
		XCTAssertEqual(failed.errorDescription, "the RealityKit render failed: timed out")
	}

	/// The errors carry their description through LocalizedError, which is what the host reads.
	func testTheErrorsCarryTheirDescriptionAsLocalizedErrors() throws {
		let error: any Error = FxGripRealityKitError.missingCamera

		XCTAssertEqual(error.localizedDescription, "the frame set no active camera")
	}
}

/// Captures the frame the effect assembles without drawing it.
private final class LayerPlaneCapturingBackend: FxGripRealityKitBackend {

	var isReady: Bool = true
	var backendIdentifier: String = "layer-plane-capturing"

	private(set) var renderCount = 0
	private(set) var root: Entity?

	private var renderer: RealityRenderer?

	func canRender(into texture: any MTLTexture) -> Bool {
		return true
	}

	func render(into texture: any MTLTexture,
				atTime seconds: TimeInterval,
				scene: FxGripRealityKitSceneBuilder) throws {
		try runOnMainActor {
			let active: RealityRenderer
			if let renderer {
				active = renderer
			} else {
				active = try RealityRenderer()
				renderer = active
			}
			active.entities.removeAll()
			active.activeCamera = nil

			try scene(active)

			renderCount += 1
			root = active.entities.first
		}
	}
}
