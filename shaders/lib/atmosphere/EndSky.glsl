/*
--------------------------------------------------------------------------------

	Revelation Shaders

	Copyright (C) 2024 HaringPro
	Apache License 2.0

	End Sky - Inspired by IterationRP
	Features: Black hole with accretion disc, orbiting planet with rings, stars, End fog

--------------------------------------------------------------------------------
*/

#if !defined INCLUDE_ATMOSPHERE_ENDSKY
#define INCLUDE_ATMOSPHERE_ENDSKY

// Settings are defined in settings.glsl:
// END_STARS_BRIGHTNESS, END_PLANET_CYCLE, END_MANUAL_PLANET_CYCLE,
// END_ACCRETION_DISC_ANGLE, END_BLACKHOLE_QUALITY

//================================================================================================//
// Timer and Light Direction
//================================================================================================//

// Compute black hole direction from azimuth and altitude settings
vec3 ComputeBlackHoleDirection() {
	float azimuthRad = END_BLACKHOLE_AZIMUTH * PI / 180.0;
	float altitudeRad = END_BLACKHOLE_ALTITUDE * PI / 180.0;
	
	// Spherical to Cartesian: East=+X, Up=+Y, South=+Z
	float cosAlt = cos(altitudeRad);
	return normalize(vec3(
		cos(azimuthRad) * cosAlt,  // X (East-West)
		sin(altitudeRad),           // Y (Up-Down)
		sin(azimuthRad) * cosAlt    // Z (North-South)
	));
}

// End-specific black hole direction
const vec3 endBlackHoleDirection = vec3(
	cos(END_BLACKHOLE_AZIMUTH * 0.01745329) * cos(END_BLACKHOLE_ALTITUDE * 0.01745329),
	sin(END_BLACKHOLE_ALTITUDE * 0.01745329),
	sin(END_BLACKHOLE_AZIMUTH * 0.01745329) * cos(END_BLACKHOLE_ALTITUDE * 0.01745329)
);

vec3 GetEndLightDirection() {
	return normalize(endBlackHoleDirection);
}

// Get the average color of the accretion disc (for lighting)
vec3 GetEndLightColor() {
	// Use average temperature of accretion disc for lighting color
	float avgTemperature = END_BLACKHOLE_TEMPERATURE + 50.0; // Slightly warmer than base
	return Blackbody(avgTemperature) * 0.8; // Slightly dimmed for lighting
}

// Time factor for planet animation
float GetEndTimeFactor() {
	#if END_MANUAL_PLANET_CYCLE >= 0
		return fract(float(END_MANUAL_PLANET_CYCLE) / 360.0 + 0.282) * TAU;
	#else
		return fract(frameTimeCounter * ((1.0 / 60.0) / END_PLANET_CYCLE) + 0.282) * TAU;
	#endif
}

// Check if the black hole is occluded by the End planet
// Returns 0.0 if fully occluded, 1.0 if fully visible
float GetEndPlanetOcclusion(vec3 rayDir) {
	const float Rground = 20e6;
	vec3 eye = vec3(0.0, Rground + 15e6, 0.0);
	
	float timeFactor = GetEndTimeFactor();
	
	// Planet rotation (must match RenderEndPlanet)
	float angleX = -1.57079633 + (0.2 * sin(timeFactor + 3.0) - 0.1);
	float angleY = timeFactor;
	
	mat3 eyeRotationMatrixX = mat3(1.0, 0.0, 0.0, 0.0, cos(angleX), -sin(angleX), 0.0, sin(angleX), cos(angleX));
	mat3 eyeRotationMatrixY = mat3(cos(angleY), 0.0, sin(angleY), 0.0, 1.0, 0.0, -sin(angleY), 0.0, cos(angleY));
	mat3 eyeRotationMatrix = eyeRotationMatrixX * eyeRotationMatrixY;
	
	// Transform ray direction to planet's local space
	vec3 localRayDir = eyeRotationMatrix * rayDir;
	
	// Check intersection with planet sphere
	vec2 intersection = RaySphereIntersection(eye, localRayDir, Rground);
	
	// If ray intersects planet (intersection.y > 0 means valid hit in front)
	if (intersection.y > 0.0 && intersection.x > 0.0) {
		return 0.0; // Occluded by planet
	}
	
	return 1.0; // Not occluded
}

// Planet shadow factor (visibility based on orbit position)
float GetPlanetShadow(float timeFactor) {
	return smoothstep(0.62, 0.35, timeFactor) + smoothstep(1.6, 1.87, timeFactor);
}

//================================================================================================//
// Utility Functions
//================================================================================================//

// Blackbody radiation color from temperature
vec3 BlackbodyXyz(float temperature) {
	const mat2x4 splineX = mat2x4(-0.2661293e9, -0.2343589e6, 0.8776956e3, 0.179910,
	                              -3.0258469e9,  2.1070479e6, 0.2226347e3, 0.240390);

	const mat3x4 splineY = mat3x4(-1.1063814, -1.34811020, 2.18555832, -0.20219683,
	                              -0.9549476, -1.37418593, 2.09137015, -0.16748867,
	                               3.0817580, -5.87338670, 3.75112997, -0.37001483);

	float rt = 1.0 / temperature;
	float rt2 = rt * rt;
	vec4 coeffX = vec4(rt2 * rt, rt2, rt, 1.0);

	float x = dot(coeffX, temperature < 4000.0 ? splineX[0] : splineX[1]);
	float x2 = x * x;
	vec4 coeffY = vec4(x2 * x, x2, x, 1.0);

	float z = 1.0 / dot(coeffY, temperature < 2222.0 ? splineY[0] : temperature < 4000.0 ? splineY[1] : splineY[2]);

	vec3 xyz = vec3(x * z, 1.0, z);
	xyz.z -= xyz.x + 1.0;

	return xyz;
}

vec3 Blackbody(float temperature) {
	const mat3 xyzToSrgb = mat3( 3.24097, -0.96924,  0.05563,
	                            -1.53738,  1.87597, -0.20398,
	                            -0.49861,  0.04156,  1.05697);

	return max(xyzToSrgb * BlackbodyXyz(temperature), vec3(0.0));
}

// Ray-plane intersection
vec3 RayPlaneIntersection(vec3 ori, vec3 dir, vec3 normal) {
	float rayPlaneAngle = dot(dir, normal);

	float planeRayDist = 1e8;
	vec3 intersectionPos = dir * planeRayDist;

	if (abs(rayPlaneAngle) > 0.0001) {
		planeRayDist = dot(-ori, normal) / rayPlaneAngle;
		intersectionPos = ori + dir * planeRayDist;
	}

	return intersectionPos;
}

// Hash function for star generation
float HashWellons32_Linear(float x) {
	float p = floor(x);
	float f = x - p;

	uvec2 a = uint(p) + uvec2(0u, 1u);
	a ^= a >> 17;
	a *= 0xed5ad4bbu;
	a ^= a >> 11;
	a *= 0xac4c1b51u;
	a ^= a >> 15;
	a *= 0x31848babu;
	a ^= a >> 14;

	return mix(float(a.x) / float(0xffffffffu), float(a.y) / float(0xffffffffu), f);
}

// Mie phase function
float EndMiePhase(float g, float nu) {
	float gg = g * g;
	float k = 0.1193662 * (1.0 - gg) / (2.0 + gg);
	return k * (1.0 + nu * nu) * pow(1.0 + gg - 2.0 * g * nu, -1.5);
}

// Curve to linear conversion
float CurveToLinear(float c) {
	return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
}

//================================================================================================//
// Gravitational Lensing
//================================================================================================//

// Apply gravitational lensing distortion to ray direction
// Based on Einstein ring formula: deflection angle ~ 4GM/(c²b) where b is impact parameter
vec3 ApplyGravitationalLensing(vec3 rayDir, vec3 blackHoleDir, float eventHorizonRadius) {
	#ifndef END_GRAVITATIONAL_LENSING
		return rayDir;
	#endif
	
	// Impact parameter - perpendicular distance from ray to black hole center
	float cosAngle = dot(rayDir, blackHoleDir);
	float sinAngle = sqrt(max(0.0, 1.0 - cosAngle * cosAngle));
	
	// Angular distance from black hole center
	float angularDistance = acos(clamp(cosAngle, -1.0, 1.0));
	
	// Schwarzschild radius (event horizon) defines the lensing strength
	float schwarzschildRadius = eventHorizonRadius * 0.05; // Angular size of event horizon
	
	// Einstein ring radius is at sqrt(4GM/c²D) ~ proportional to sqrt of Schwarzschild radius
	float einsteinRadius = schwarzschildRadius * 2.0 * END_LENSING_STRENGTH;
	
	// Deflection is strongest near the Einstein radius
	// Using simplified gravitational lensing formula
	if (angularDistance < einsteinRadius * 3.0 && angularDistance > schwarzschildRadius * 0.5) {
		// Deflection angle calculation (simplified Schwarzschild lensing)
		float impactParam = max(angularDistance, schwarzschildRadius * 0.6);
		float deflection = (schwarzschildRadius * schwarzschildRadius * END_LENSING_STRENGTH) / (impactParam * impactParam);
		deflection = min(deflection, 0.5); // Cap maximum deflection
		
		// Direction from black hole to ray (perpendicular component)
		vec3 toRay = normalize(rayDir - blackHoleDir * cosAngle);
		
		// Apply radial deflection - rays bend toward the black hole
		// This creates the characteristic "wrapping" of light around the black hole
		vec3 deflectedDir = normalize(rayDir - toRay * deflection);
		
		// Smooth transition at the edges
		float edgeFade = smoothstep(0.0, einsteinRadius * 0.5, angularDistance - schwarzschildRadius * 0.5);
		edgeFade *= smoothstep(einsteinRadius * 3.0, einsteinRadius * 2.0, angularDistance);
		
		return normalize(mix(rayDir, deflectedDir, edgeFade));
	}
	
	return rayDir;
}

//================================================================================================//
// Star Rendering
//================================================================================================//

vec3 RenderEndStars(vec3 worldDir, vec3 lightDir) {
	// Apply gravitational lensing to star positions
	#ifdef END_GRAVITATIONAL_LENSING
		vec3 lensedDir = ApplyGravitationalLensing(worldDir, lightDir, END_BLACKHOLE_RADIUS);
	#else
		vec3 lensedDir = worldDir;
	#endif
	
	// Slowly rotate stars
	float angleY = frameTimeCounter * 0.001;
	mat3 eyeRotationMatrixY = mat3(cos(angleY), 0.0, sin(angleY), 
	                                0.0, 1.0, 0.0, 
	                                -sin(angleY), 0.0, cos(angleY));

	lensedDir = eyeRotationMatrixY * lensedDir;

	const float scale = 384.0;
	const float coverage = 0.007;
	const float maxLuminance = 0.03 * END_STARS_BRIGHTNESS;
	const float minTemperature = 4000.0;
	const float maxTemperature = 9000.0;

	// Rotate direction based on light
	float cosine = dot(lightDir, vec3(0.0, 0.0, 1.0));
	vec3 axis = cross(lightDir, vec3(0.0, 0.0, 1.0));
	float cosecantSquared = 1.0 / dot(axis, axis);
	lensedDir = cosine * lensedDir + cross(axis, lensedDir) + (cosecantSquared - cosecantSquared * cosine) * dot(axis, lensedDir) * axis;

	vec3 p = lensedDir * scale;
	ivec3 i = ivec3(floor(p));
	vec3 f = p - i;
	float r = dot(f - 0.5, f - 0.5);

	vec3 i3 = fract(vec3(i) * vec3(443.897, 441.423, 437.195));
	i3 += dot(i3, i3.yzx + 19.19);
	vec2 hash = fract((i3.xx + i3.yz) * i3.zy);
	hash.y = 2.0 * hash.y - 4.0 * hash.y * hash.y + 3.0 * hash.y * hash.y * hash.y;

	float c = linearstep(1.0 - coverage, 1.0, hash.x);
	vec3 starColor = (maxLuminance * linearstep(0.25, 0.0, r) * c * c) * Blackbody(mix(minTemperature, maxTemperature, hash.y));
	
	// Magnification effect near black hole (lensing brightens stars near the Einstein ring)
	#ifdef END_GRAVITATIONAL_LENSING
		float angularDist = acos(clamp(dot(worldDir, lightDir), -1.0, 1.0));
		float einsteinRadius = END_BLACKHOLE_RADIUS * 0.1 * END_LENSING_STRENGTH;
		float magnification = 1.0 + smoothstep(einsteinRadius * 2.0, einsteinRadius * 0.8, angularDist) * 
		                            smoothstep(einsteinRadius * 0.3, einsteinRadius * 0.5, angularDist) * 2.0;
		starColor *= magnification;
	#endif
	
	return starColor;
}

//================================================================================================//
// Planet Surface Scattering
//================================================================================================//

vec3 PlanetH(vec3 albedo, float a) {
	vec3 R = sqrt(vec3(1.0) - albedo);
	vec3 r = (1.0 - R) / (1.0 + R);
	vec3 H = r + (0.5 - r * a) * log((1.0 + a) / a);
	H *= albedo * a;
	return 1.0 / (1.0 - H);
}

vec3 PlanetPPSS(vec3 albedo, vec3 normal, vec3 eyeDir, vec3 lightDir) {
	float NdotL = dot(normal, lightDir);
	float NdotV = dot(normal, eyeDir);
	albedo *= curve(saturate(NdotL));

	vec3 color = albedo * PlanetH(albedo, NdotL) * PlanetH(albedo, NdotV) / (4.0 * PI * (NdotL + NdotV));
	return saturate(color);
}

float Disc(float a, float s, float h) {
	float disc = curve(saturate((a - (1.0 - s)) * h));
	return disc * disc;
}

//================================================================================================//
// Planet and Ring System
//================================================================================================//

void RenderEndPlanet(inout vec3 color, vec3 eye, vec3 rayDir, float timeFactor, float planetShadow) {
	const float Rground = 20e6;
	const float Ratmo = 20.1e6;
	eye.y += Rground;
	eye.y += 15e6;

	vec3 lightDir = GetEndLightDirection();
	float VdotL = dot(lightDir, rayDir);
	float mie = EndMiePhase(0.8, VdotL);

	// Planet rotation
	float angleX = -1.57079633 + (0.2 * sin(timeFactor + 3.0) - 0.1);
	float angleY = timeFactor;

	mat3 eyeRotationMatrixX = mat3(1.0, 0.0, 0.0, 0.0, cos(angleX), -sin(angleX), 0.0, sin(angleX), cos(angleX));
	mat3 eyeRotationMatrixY = mat3(cos(angleY), 0.0, sin(angleY), 0.0, 1.0, 0.0, -sin(angleY), 0.0, cos(angleY));
	mat3 eyeRotationMatrix = eyeRotationMatrixX * eyeRotationMatrixY;

	float ringAngle = 0.008 * sin(timeFactor + 4.6);
	mat3 ringRotationMatrix = mat3(1.0, 0.0, 0.0,
	                               0.0, cos(ringAngle), sin(ringAngle),
	                               0.0, -sin(ringAngle), cos(ringAngle));
	mat3 ringRotationMatrixInverse = transpose(ringRotationMatrix);

	rayDir = eyeRotationMatrix * rayDir;
	lightDir = eyeRotationMatrix * lightDir;

	vec3 rayDirRing = ringRotationMatrix * rayDir;
	vec3 lightDirRing = ringRotationMatrix * lightDir;

	vec3 ringOrigin = vec3(0.0, cos(ringAngle), sin(ringAngle)) * (eye.y / Rground);
	vec2 ringRadius = vec2(1.6, 2.6);

	vec3 surface = vec3(0.0);
	float LdotR = dot(rayDir, -lightDir);

	vec2 groundIntersection = RaySphereIntersection(eye, rayDir, Rground);
	vec2 topAtmoIntersection = RaySphereIntersection(eye, rayDir, Ratmo);

	vec3 surfacePos = rayDir * groundIntersection.x;
	vec3 surfaceNormal = normalize(surfacePos + vec3(0.0, eye.y, 0.0));

	// Planet surface
	if (groundIntersection.y > 0.0) {
		color *= 0.0;

		const vec3 surfaceAlbedo = vec3(0.98, 0.87, 0.55) * 0.96;
		surface = PlanetPPSS(surfaceAlbedo, surfaceNormal, -rayDir, lightDir);
		surface *= 50; // Brighter diffuse for End planet

		// Ring shadow on planet
		vec3 origin = ringOrigin + surfacePos / Rground;
		vec3 rayPos = RayPlaneIntersection(origin, lightDirRing, vec3(0.0, 0.0, 1.0));
		float rayRadiusShadow = length(rayPos);

		if (rayRadiusShadow > ringRadius.x && rayRadiusShadow < ringRadius.y && dot(rayPos - origin, lightDirRing) > 0.0) {
			float position = rayRadiusShadow * 15.0 + 6.0;
			float accum = 0.0;
			float alpha = 0.5;

			for (int i = 0; i < 4; i++) {
				accum += alpha * HashWellons32_Linear(position);
				position *= 4.0;
				alpha *= 0.45;
			}

			surface *= exp(-CurveToLinear(saturate(accum - 0.1) * 1.6) * smoothstep(ringRadius.x, ringRadius.x * 1.1, rayRadiusShadow));
		}

		// Ring lighting on surface
		float UdotN = saturate(dot(ringRotationMatrixInverse[2], surfaceNormal));
		float DdotN = saturate(dot(-ringRotationMatrixInverse[2], surfaceNormal));
		float OLdotN = saturate(dot(ringRotationMatrixInverse * normalize(vec3(-lightDir.xy, 0.0)), surfaceNormal));

		float ringLighting = Disc(UdotN, 1.2, 1.5) * (1.0 - Disc(UdotN, 3.4, 0.3));
		ringLighting += Disc(DdotN, 1.2, 1.5) * (1.0 - Disc(DdotN, 3.4, 0.3));
		ringLighting *= 1.0 - Disc(OLdotN, 0.7, 1.3);

		surface += surfaceAlbedo * (1.5e-4 + ringLighting * 0.01);
	}

	// Atmosphere halo
	if (topAtmoIntersection.y > 0.0) {
		float isGround = step(0.0, groundIntersection.y);
		float thickness = (topAtmoIntersection.y - topAtmoIntersection.x - (groundIntersection.y - groundIntersection.x) * isGround) * 1e-7;
		float topAtmoMie = mie * thickness * thickness;
		topAtmoMie *= mix(1.0, smoothstep(0.9, 0.4, dot(surfaceNormal, normalize(eye))), isGround);
		surface += topAtmoMie * vec3(0.65, 0.7, 1.0);
	}

	color += surface * 0.9;

	// Rings
	float inRing = saturate(abs(ringAngle) * 3000.0 - 0.8);
	float ring = 0.0;
	float transmittance = 1.0;

	if (rayDirRing.z * ringAngle < 0.0) {
		vec3 origin = vec3(0.0, cos(ringAngle), sin(ringAngle)) * (eye.y / Rground);
		vec3 ringPos = RayPlaneIntersection(origin, rayDirRing, vec3(0.0, 0.0, 1.0));
		float rayRadiusRing = length(ringPos);

		if (rayRadiusRing > ringRadius.x && rayRadiusRing < ringRadius.y) {
			float position = rayRadiusRing * 15.0 + 6.0;
			float accum = 0.0;
			float alpha = 0.5;

			for (int i = 0; i < 6; i++) {
				accum += alpha * HashWellons32_Linear(position);
				position *= 4.0;
				alpha *= 0.45;
			}

			ring = CurveToLinear(saturate(accum - 0.15) * 1.4);
			ring *= smoothstep(ringRadius.x, ringRadius.x * 1.1, rayRadiusRing);

			if (ringPos.y < 0.0 && groundIntersection.y > 0.0) {
				ring *= 0.0;
			} else {
				transmittance *= exp2(-ring * 2.5);
			}

			float d = length(cross(lightDirRing, ringPos));
			ring *= 0.98 * max(smoothstep(0.8, 1.2, d), step(0.0, dot(lightDirRing, ringPos))) + 0.02;
		}
	}

	ring = mix(planetShadow * 0.49 + 0.01, ring, inRing);
	ring *= 1.0 + mie * 10.0 * planetShadow;

	transmittance = mix(0.7, transmittance, inRing);

	color *= transmittance;
	color += ring * (0.04 * vec3(1.0, 0.85, 0.60));
}

//================================================================================================//
// 3D Noise for Accretion Disc
//================================================================================================//

float Get3DNoiseEnd(vec3 pos) {
	vec3 p = floor(pos);
	vec3 f = pos - p;

	vec2 uv = vec2(55.0, 0.0) * p.y + p.xz + f.xz;
	vec2 noise = textureLod(noisetex, uv / 128.0, 0.0).zw;

	return mix(noise.x, noise.y, f.y);
}

//================================================================================================//
// Photon Sphere (Einstein Ring)
//================================================================================================//

// Render the photon sphere - where light orbits the black hole
// This appears as a bright ring at the photon sphere radius (1.5x Schwarzschild radius)
vec3 RenderPhotonSphere(vec3 rayDir, vec3 lightDir, float eventHorizon) {
	#ifndef END_PHOTON_SPHERE
		return vec3(0.0);
	#endif
	
	// Photon sphere is at 1.5x the Schwarzschild radius (event horizon)
	float photonSphereRadius = eventHorizon * 1.5;
	
	// Angular distance from black hole center
	float cosAngle = dot(rayDir, lightDir);
	float angularDist = acos(clamp(cosAngle, -1.0, 1.0));
	
	// Convert to "radial" distance in screen space (approximate)
	float screenRadius = sin(angularDist);
	
	// Photon sphere angular size
	float photonAngularSize = photonSphereRadius * 0.03; // Scale factor for visibility
	
	// Ring shape - sharp falloff on both sides
	float ringCenter = photonAngularSize;
	float ringWidth = photonAngularSize * 0.15;
	
	// Create sharp ring at photon sphere
	float ring = exp(-pow((angularDist - ringCenter) / ringWidth, 2.0));
	
	// Add secondary "inner shadow" ring just inside photon sphere
	float innerRing = exp(-pow((angularDist - ringCenter * 0.7) / (ringWidth * 0.8), 2.0)) * 0.5;
	
	// Combine rings
	float photonRing = ring + innerRing;
	
	// Color - bluish-white hot glow (very high temperature)
	vec3 photonColor = Blackbody(12000.0) * photonRing * END_PHOTON_SPHERE_BRIGHTNESS * 0.3;
	
	// Add subtle chromatic variation around the ring
	float azimuth = atan(rayDir.z - lightDir.z * cosAngle, rayDir.x - lightDir.x * cosAngle);
	photonColor *= 1.0 + 0.2 * sin(azimuth * 4.0 + frameTimeCounter * 0.5);
	
	return max(photonColor, vec3(0.0));
}

//================================================================================================//
// Black Hole and Accretion Disc
//================================================================================================//

void RenderBlackHoleAccretionDisc(inout vec3 color, vec3 rayDir, vec3 lightDir, float dither) {
	vec3 eye = -lightDir * 8.0;
	vec3 rayPos = eye + rayDir * 3.0;

	// Rotate disc to face the camera with configurable tilt angle
	// First rotate 90 degrees around Y to align with X-axis black hole position
	mat3 rotY90 = mat3(0.0, 0.0, 1.0,
	                   0.0, 1.0, 0.0,
	                   -1.0, 0.0, 0.0);
	
	// Apply pitch rotation to tilt disc towards viewer (X-axis rotation)
	// This controls how much of the disc surface we see vs edge-on view
	float discAngle = END_ACCRETION_DISC_ANGLE * PI / 180.0;
	mat3 discTilt = mat3(1.0, 0.0, 0.0,
	                     0.0, cos(discAngle), -sin(discAngle),
	                     0.0, sin(discAngle), cos(discAngle));
	
	mat3 rotation = discTilt * rotY90;

	vec3 result = vec3(0.0);
	float transmittance = 1.0;

	const float stepLength = 0.2;

	#if END_BLACKHOLE_QUALITY == 0
		rayPos += rayDir * dither * (stepLength * 2.0);
		const int maxSteps = 25;
	#else
		rayPos += rayDir * dither * stepLength;
		const int maxSteps = 50;
	#endif

	for (int i = 0; i < maxSteps; i++) {
		if (transmittance < 0.0001) break;

		vec3 discPos = rotation * rayPos;

		float r = length(discPos);
		float p = atan(discPos.z, -discPos.x);
		float h = discPos.y;

		// Disc bloom/glow (black hole event horizon)
		float eventHorizon = END_BLACKHOLE_RADIUS;
		float bloomDisc = length(vec2(length(discPos.xz) - eventHorizon, discPos.y + 0.02));
		bloomDisc = step(eventHorizon * 0.53, r) / (bloomDisc * bloomDisc * bloomDisc + 0.001);

		vec3 discColor = vec3(0.827, 0.994, 1.566) * (bloomDisc * 0.1 * END_BLACKHOLE_BRIGHTNESS);

		float discGradient = saturate(1.09 - r * 0.15);
		
		// ISCO (Innermost Stable Circular Orbit) gap - dark region near event horizon
		// In real black holes, no stable orbits exist inside ISCO (~3x Schwarzschild radius for non-spinning)
		#ifdef END_ISCO_ENABLED
			float iscoRadius = eventHorizon * END_ISCO_RADIUS;
			float iscoFade = smoothstep(eventHorizon * 0.8, iscoRadius, r);
			discGradient *= iscoFade;
		#endif

		float thickness = 1.0 - (abs(h) / discGradient) * 20.0;
		float baseDensity = CurveToLinear(discGradient) * (1.0 - discGradient) * 12.207;
		float hazeDensity = saturate(thickness + 1.0) * 0.03 / (h * h + CurveToLinear(r - 0.1) * 1e-3);
		float density = saturate(mix(baseDensity * saturate(thickness), hazeDensity * hazeDensity, 0.1));

		if (density > 0.0001) {
			// Enhanced turbulent noise for dusty appearance
			vec3 discCoord = vec3(r * 30.0, p * 5.0, h * 8.0);

			float fbm = 0.0;
			float alpha = 1.0;
			vec3 bias = frameTimeCounter * vec3(0.2, 0.15, 0.0);
			
			// More octaves for turbulent dusty look
			for (int j = 0; j < 5; j++) {
				float noise = Get3DNoiseEnd(discCoord);
				fbm += alpha * abs(noise - 0.5) * 2.0; // Turbulence (abs for sharp features)
				discCoord = (discCoord + bias) * 2.5;
				alpha *= 0.6;
			}
			
			// Add more variation and turbulence
			fbm = saturate(fbm * 1.2 - 0.5);
			fbm = fbm * fbm * (3.0 - 2.0 * fbm); // Smoothstep for contrast
			fbm = fbm * 0.7 + 0.3; // Keep some base density

			density *= fbm * baseDensity;

			float glowGradient = CurveToLinear(1.0 - discGradient);
			float glowStrength = 1.0 / (glowGradient * 150.0 + 0.001);

			// User-configurable temperature for blackbody radiation
			float glowTemperature = END_BLACKHOLE_TEMPERATURE + glowStrength * 100.0;
			
			// User-configurable Doppler effect
			float phase = sin(p - 1.07);
			glowTemperature *= phase * END_DOPPLER_STRENGTH + 1.0;

			// Pure blackbody radiation with user brightness control
			vec3 glow = Blackbody(glowTemperature) * glowStrength * (END_BLACKHOLE_BRIGHTNESS);
			glow *= phase * (END_DOPPLER_STRENGTH * 1.5) + 1.0;
			
			// Relativistic beaming - approaching side of disc is significantly brighter
			// This is separate from Doppler shift and represents the focusing of light
			// due to relativistic motion (headlight effect)
			#ifdef END_RELATIVISTIC_BEAMING
				// Calculate velocity direction relative to viewer
				// Material orbits counter-clockwise when viewed from above
				float orbitalVelocity = 0.6; // Fraction of speed of light at inner disc
				float velocityFactor = orbitalVelocity / (r * 0.5 + 0.5); // Faster closer to center
				velocityFactor = min(velocityFactor, 0.9); // Cap at 90% speed of light
				
				// Beaming factor - approaching side (positive phase) is brighter
				// Using simplified relativistic beaming formula: I_obs = I_emit * D^(3+alpha)
				// where D is the Doppler factor
				float dopplerFactor = 1.0 / (1.0 - velocityFactor * phase);
				float beamingPower = 2.0 + END_BEAMING_STRENGTH; // Exponent for beaming
				float beaming = pow(max(dopplerFactor, 0.3), beamingPower);
				beaming = mix(1.0, beaming, END_BEAMING_STRENGTH);
				
				glow *= beaming;
			#endif

			#if END_BLACKHOLE_QUALITY == 0
				float stepTransmittance = exp2(-density * 16.0); // Denser for dusty look
			#else
				float stepTransmittance = exp2(-density * 8.0); // Denser for dusty look
			#endif
			transmittance *= stepTransmittance;

			discColor += (1.0 - stepTransmittance) * glow;
		}

		result += discColor * transmittance;

		// Gravitational light bending
		rayDir = normalize(rayDir - normalize(rayPos) / (r * r + 1e-20) * 0.06);
		rayPos += rayDir * stepLength;

		#if END_BLACKHOLE_QUALITY == 0
			r = length(rayPos);
			rayDir = normalize(rayDir - normalize(rayPos) / (r * r + 1e-20) * 0.06);
			rayPos += rayDir * stepLength;
		#endif
	}

	// No artificial dimming - let the blackbody radiation shine naturally!
	// The brightness is now controlled by END_BLACKHOLE_BRIGHTNESS setting

	color *= transmittance;
	color += result;
}

//================================================================================================//
// End Fog
//================================================================================================//

void ApplyEndFog(inout vec3 color, float dist, vec3 worldDir, float planetShadow) {
	vec3 lightDir = GetEndLightDirection();
	float VdotL = dot(lightDir, worldDir);

	float timeFactor = GetEndTimeFactor();

	float angleX = -1.57079633 + (0.2 * sin(timeFactor + 3.0) - 0.1) - 0.008 * sin(timeFactor + 4.7);
	float angleY = timeFactor;

	mat3 eyeRotationMatrixX = mat3(1.0, 0.0, 0.0, 0.0, cos(angleX), -sin(angleX), 0.0, sin(angleX), cos(angleX));
	mat3 eyeRotationMatrixY = mat3(cos(angleY), 0.0, sin(angleY), 0.0, 1.0, 0.0, -sin(angleY), 0.0, cos(angleY));
	mat3 eyeRotationMatrix = eyeRotationMatrixX * eyeRotationMatrixY;

	worldDir = eyeRotationMatrix * worldDir;

	dist = min(dist, 1024.0);
	float h = abs(worldDir.z) * dist * 0.03;
	float density = (1.0 - exp2(-h)) / h * dist;

	const float SUNLIGHT_INTENSITY = 1.0;
	density *= EndMiePhase(0.4, VdotL) * (6e-5 * SUNLIGHT_INTENSITY) * planetShadow + (2e-6 * SUNLIGHT_INTENSITY);
	density *= planetShadow * 0.93 + 0.07;

	color += vec3(density);
}

//================================================================================================//
// Main End Sky Rendering Function
//================================================================================================//

vec3 RenderEndSky(vec3 worldDir, float dither) {
	vec3 color = vec3(0.0);

	float timeFactor = GetEndTimeFactor();
	float planetShadow = GetPlanetShadow(timeFactor);
	vec3 lightDir = GetEndLightDirection();

	// Render stars first (with gravitational lensing if enabled)
	color += RenderEndStars(worldDir, lightDir);
	
	// Render photon sphere (Einstein ring effect)
	#ifdef END_PHOTON_SPHERE
		color += RenderPhotonSphere(worldDir, lightDir, END_BLACKHOLE_RADIUS);
	#endif

	// Render black hole and accretion disc
	RenderBlackHoleAccretionDisc(color, worldDir, lightDir, dither);

	// Render orbiting planet
	RenderEndPlanet(color, vec3(0.0), worldDir, timeFactor, planetShadow);

	return max(color, vec3(0.0));
}

vec3 RenderEndSkyWithFog(vec3 worldDir, float dist, float dither) {
	vec3 color = RenderEndSky(worldDir, dither);

	float timeFactor = GetEndTimeFactor();
	float planetShadow = GetPlanetShadow(timeFactor);

	// Apply End fog
	ApplyEndFog(color, dist, worldDir, planetShadow);

	return color;
}

#endif // INCLUDE_ATMOSPHERE_ENDSKY
