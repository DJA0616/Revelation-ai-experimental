/*
--------------------------------------------------------------------------------

	Revelation Shaders

	Copyright (C) 2024 HaringPro
	Apache License 2.0

--------------------------------------------------------------------------------
*/

//======// Fix for https://github.com/HaringPro/Revelation/issues/18 //===========================//

in ivec2 vaUV2;

//======// Utility //=============================================================================//

#include "/lib/Utility.glsl"

//======// Output //==============================================================================//

out vec2 texCoord;

// out vec3 viewPos;
out vec3 vectorData; // Minecraf position in water, vertColor in other materials

// flat out mat3 tbnMatrix;

flat out uint isWater;

//======// Attribute //===========================================================================//

in vec3 vaPosition;
in vec4 vaColor;
in vec2 vaUV0;
in vec3 vaNormal;

in vec4 mc_Entity;
in vec4 at_tangent;

//======// Uniform //=============================================================================//

uniform vec3 chunkOffset;

uniform mat3 normalMatrix;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;

uniform vec3 cameraPosition;
uniform mat4 shadowModelViewInverse;

uniform int blockEntityId;

uniform mat4 shadowProjection;

//======// Function //============================================================================//

#include "/lib/lighting/shadow/Common.glsl"

#ifdef WORLD_THE_END
	// Build rotation matrix to rotate shadows from vanilla direction to black hole direction
	mat3 BuildEndShadowRotation() {
		// Black hole direction from settings (with -45-degree correction)
		float azimuthRad = (END_BLACKHOLE_AZIMUTH - 45.0) * 0.01745329;
		float altitudeRad = END_BLACKHOLE_ALTITUDE * 0.01745329;
		float cosAlt = cos(altitudeRad);
		vec3 blackHoleDir = normalize(vec3(cos(azimuthRad) * cosAlt, sin(altitudeRad), sin(azimuthRad) * cosAlt));
		
		// Get the vanilla shadow direction (the direction the shadow map is rendered from)
		vec3 vanillaLightDir = normalize(vec3(shadowModelViewInverse[2].xyz));
		
		// Build rotation matrix from vanilla to black hole direction using Rodrigues' formula
		vec3 axis = cross(vanillaLightDir, blackHoleDir);
		float axisLen = length(axis);
		
		if (axisLen < 0.001) {
			// Directions are nearly parallel
			if (dot(vanillaLightDir, blackHoleDir) > 0.0) {
				return mat3(1.0); // Same direction, no rotation
			} else {
				// Opposite direction, rotate 180 degrees around any perpendicular axis
				vec3 perp = abs(vanillaLightDir.x) < 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
				perp = normalize(cross(vanillaLightDir, perp));
				return mat3(
					2.0 * perp.x * perp.x - 1.0, 2.0 * perp.x * perp.y, 2.0 * perp.x * perp.z,
					2.0 * perp.y * perp.x, 2.0 * perp.y * perp.y - 1.0, 2.0 * perp.y * perp.z,
					2.0 * perp.z * perp.x, 2.0 * perp.z * perp.y, 2.0 * perp.z * perp.z - 1.0
				);
			}
		}
		
		axis /= axisLen;
		float cosAngle = dot(vanillaLightDir, blackHoleDir);
		float sinAngle = axisLen;
		
		// Rodrigues' rotation formula
		mat3 K = mat3(
			0.0, -axis.z, axis.y,
			axis.z, 0.0, -axis.x,
			-axis.y, axis.x, 0.0
		);
		
		return mat3(1.0) + sinAngle * K + (1.0 - cosAngle) * (K * K);
	}
#endif

//======// Main //================================================================================//
void main() {
	if (blockEntityId == 10030) {
		gl_Position = vec4(-1.0);
		return;
	}

    vec3 normal = normalize(normalMatrix * vaNormal);
	#ifdef SHADOW_BACKFACE_CULLING
		if (normal.z < 0.0) {
			gl_Position = vec4(-1.0);
			return;
		}
	#endif

	texCoord = vaUV0;

	vec3 viewPos = transMAD(modelViewMatrix, vaPosition + chunkOffset);
	
	#ifdef WORLD_THE_END
		// Apply rotation to transform shadow rendering direction to black hole direction
		mat3 rotationMatrix = BuildEndShadowRotation();
		viewPos = rotationMatrix * viewPos;
	#endif

	isWater = 0u;
	if (int(mc_Entity.x) == 10003) {
		isWater = 1u;
		vectorData = transMAD(shadowModelViewInverse, viewPos) + cameraPosition;
	} else {
		vectorData = vaColor.rgb;
	}

	gl_Position.xyz = DistortShadowSpace(projMAD(projectionMatrix, viewPos));
	gl_Position.w = 1.0;
}