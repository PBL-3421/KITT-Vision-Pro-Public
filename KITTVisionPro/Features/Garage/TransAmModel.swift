import RealityKit
import UIKit

/// Original, hand-built third-generation Trans Am interpretation in meters.
/// All geometry is generated here; there are no downloaded model dependencies.
@MainActor
enum TransAmModel {
    private static let paint = surface(UIColor(white: 0.075, alpha: 1), metallic: 0.65, roughness: 0.24)
    private static let rubber = surface(UIColor(white: 0.025, alpha: 1), roughness: 0.92)
    private static let black = surface(UIColor(white: 0.012, alpha: 1), roughness: 0.4)
    private static let alloy = surface(UIColor(white: 0.32, alpha: 1), metallic: 0.85, roughness: 0.24)
    private static let trim = surface(UIColor(white: 0.095, alpha: 1), metallic: 0.65, roughness: 0.28)
    private static let glass: PhysicallyBasedMaterial = {
        var material = surface(UIColor(red: 0.045, green: 0.075, blue: 0.095, alpha: 1), metallic: 0.15, roughness: 0.08)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.72))
        material.faceCulling = .none
        return material
    }()
    private static let wheelZ: [Float] = [-1.34, 1.30]

    static func make() -> Entity {
        let car = Entity()
        car.name = "Custom Trans Am"
        body(on: car)
        cabin(on: car)
        front(on: car)
        rear(on: car)
        details(on: car)
        for side: Float in [-1, 1] {
            for z in wheelZ {
                let wheel = makeWheel(side: side)
                wheel.position = [side * 0.91, 0.375, z]
                car.addChild(wheel)
            }
        }
        return car
    }

    // Upper body is a continuous curved surface, with separate side skins cut around the tires.
    private static func body(on car: Entity) {
        let count = 144
        var points: [SIMD3<Float>] = []
        var faces: [UInt32] = []
        let cross: [Float] = [-1, -0.98, -0.92, -0.78, -0.50, 0, 0.50, 0.78, 0.92, 0.98, 1]
        for row in 0...count {
            let z = -2.40 + Float(row) / Float(count) * 4.82
            let w = width(at: z)
            let top = deck(at: z)
            let fender = wheelZ.map { 0.055 * exp(-pow((z - $0) / 0.52, 2)) }.max() ?? 0
            for x in cross {
                let crown = (1 - pow(abs(x), 2)) * 0.035
                let edge = pow(abs(x), 8) * 0.08
                points.append([x * w, top + crown - edge + fender * pow(abs(x), 4), z])
            }
        }
        for row in 0..<count {
            for col in 0..<(cross.count-1) {
                quad(&faces, row * cross.count + col, (row+1) * cross.count + col,
                     (row+1) * cross.count + col+1, row * cross.count + col+1)
            }
        }
        car.addChild(mesh("Sculpted hood and fenders", points, faces, paint))

        for side: Float in [-1, 1] {
            var skin: [SIMD3<Float>] = []
            var indices: [UInt32] = []
            for row in 0...count {
                let z = -2.4 + Float(row) / Float(count) * 4.82
                let w = width(at: z)
                let top = deck(at: z) - 0.08 + (wheelZ.map { 0.055 * exp(-pow((z-$0)/0.52, 2)) }.max() ?? 0)
                var bottom: Float = 0.27
                for axle in wheelZ {
                    let dz = z - axle
                    if abs(dz) < 0.425 {
                        bottom = max(bottom, 0.375 + sqrt(max(0, 0.425*0.425 - dz*dz)))
                    }
                }
                bottom = min(top - 0.006, bottom)
                for band in 0...4 {
                    let fraction = Float(band) / 4
                    let y = bottom + (top-bottom) * fraction
                    let tuck = 0.065 * (1-fraction) + 0.015 * sin(fraction * .pi)
                    skin.append([side * (w-tuck), y, z])
                }
            }
            for row in 0..<count {
                for band in 0..<4 {
                    if side > 0 { quad(&indices, row*5+band, row*5+band+1, (row+1)*5+band+1, (row+1)*5+band) }
                    else { quad(&indices, row*5+band, (row+1)*5+band, (row+1)*5+band+1, row*5+band+1) }
                }
            }
            car.addChild(mesh("Wheel-arched side skin", skin, indices, paint))
            // Thin flared arch lips, following the same open cutout.
            for axle in wheelZ {
                var lip: [SIMD3<Float>] = []
                var lipFaces: [UInt32] = []
                for i in 0...48 {
                    let angle = Float(i) / 48 * .pi
                    for radius: Float in [0.426, 0.444] {
                        let z = axle + cos(angle) * radius
                        lip.append([side*(width(at:z)+0.007), 0.375 + sin(angle)*radius, z])
                    }
                }
                for i in 0..<48 { quad(&lipFaces, i*2, i*2+1, i*2+3, i*2+2) }
                car.addChild(mesh("Fender lip", lip, lipFaces, paint))
            }
            car.addChild(box([0.08,0.075,1.72], at:[side*0.84,0.29,-0.02], material:paint))
        }
        car.addChild(box([1.48,0.10,3.85], at:[0,0.29,-0.05], material:black))
    }

    private static func cabin(on car: Entity) {
        let windshield: [SIMD3<Float>] = [[-0.75,0.93,0.58],[0.75,0.93,0.58],
                                         [0.62,1.25,-0.12],[-0.62,1.25,-0.12]]
        car.addChild(panel("Sloped windshield", windshield, material:glass))
        outline(windshield, radius:0.014, material:paint, on:car)
        let hatch: [SIMD3<Float>] = [[-0.62,1.25,-0.97],[0.62,1.25,-0.97],
                                   [0.78,0.86,-1.76],[-0.78,0.86,-1.76]]
        car.addChild(panel("Rear glass hatch", hatch, material:glass))
        outline(hatch, radius:0.017, material:paint, on:car)
        for side: Float in [-1,1] {
            let window: [SIMD3<Float>] = [[side*0.78,0.91,0.49],[side*0.64,1.25,-0.13],
                                         [side*0.64,1.25,-0.96],[side*0.80,0.87,-1.42]]
            car.addChild(panel("Side glass", window, material:glass))
            outline(window, radius:0.015, material:paint, on:car)
            rod([side*0.64,1.25,-0.92], [side*0.79,0.89,-1.22], radius:0.022, material:paint, on:car)
            car.addChild(box([0.61,0.025,0.79], at:[side*0.34,1.267,-0.55], material:glass))
            rod([side*0.64,1.26,-0.12], [side*0.64,1.26,-0.97], radius:0.022, material:paint, on:car)
        }
        car.addChild(box([0.075,0.035,0.88], at:[0,1.27,-0.55], material:paint))
        rod([-0.64,1.26,-0.12],[0.64,1.26,-0.12],radius:0.022,material:paint,on:car)
        rod([-0.64,1.26,-0.97],[0.64,1.26,-0.97],radius:0.024,material:paint,on:car)
        // Restrained interior detail visible through the tinted windows.
        let upholstery = surface(UIColor(red:0.22,green:0.155,blue:0.10,alpha:1),roughness:0.9)
        for x: Float in [-0.37,0.37] {
            car.addChild(box([0.46,0.14,0.55],at:[x,0.58,-0.40],material:upholstery))
            let back=box([0.44,0.49,0.14],at:[x,0.88,-0.72],material:upholstery)
            back.orientation=simd_quatf(angle:-0.12,axis:[1,0,0]);car.addChild(back)
            car.addChild(box([0.26,0.15,0.13],at:[x,1.12,-0.76],material:upholstery))
        }
        car.addChild(box([1.36,0.16,0.33],at:[0,0.87,0.24],material:black))
        car.addChild(box([0.18,0.20,0.78],at:[0,0.58,-0.25],material:black))
        let steering=torus(radius:0.145,tube:0.012,segments:40,rings:8,material:black)
        steering.orientation=simd_quatf(angle:.pi/2-0.28,axis:[0,1,0])
        steering.position=[-0.37,0.99,0.07];car.addChild(steering)
        for i in 0..<8 {
            car.addChild(box([0.018,0.014,0.005],at:[-0.48+Float(i)*0.028,0.96,0.075],material:UnlitMaterial(color:i%3==0 ? .orange:.red)))
        }
    }

    private static func front(on car: Entity) {
        // Rounded custom nose cap, recessed scanner, and six lower driving lamps.
        let cap: [SIMD3<Float>] = [[-0.81,0.31,2.40],[0.81,0.31,2.40],
                                 [0.85,0.56,2.42],[-0.85,0.56,2.42]]
        car.addChild(panel("Nose fascia",cap,material:paint))
        car.addChild(box([1.54,0.135,0.075],at:[0,0.40,2.40],material:black))
        car.addChild(box([0.89,0.10,0.035],at:[0,0.65,2.26],material:black))
        let scanner=Entity();scanner.name="scanner";scanner.position=[0,0.65,2.285]
        for i in 0..<24 {
            let lamp=box([0.029,0.052,0.009],at:[Float(i)*0.032-0.368,0,0],material:UnlitMaterial(color:.red))
            lamp.name="scanner-\(i)";scanner.addChild(lamp)
        }
        car.addChild(scanner)
        let red=PointLight();red.light.color = .red;red.light.intensity=65
        red.light.attenuationRadius=1.8;red.position=[0,0.63,2.43];car.addChild(red)
        for side: Float in [-1,1] {
            for i in 0..<3 {
                let x=side*(0.34+Float(i)*0.145)
                car.addChild(box([0.127,0.069,0.012],at:[x,0.405,2.448],material:UnlitMaterial(color:UIColor(red:0.62,green:0.72,blue:0.8,alpha:1))))
                for division in 1..<4 {
                    car.addChild(box([0.002,0.067,0.013],at:[x-0.063+Float(division)*0.032,0.405,2.451],material:trim))
                }
            }
            // Closed pop-up lamp covers and hood shut-lines.
            let cover: [SIMD3<Float>] = [[side*0.45,0.779,1.70],[side*0.77,0.755,1.70],
                                       [side*0.78,0.702,2.04],[side*0.45,0.72,2.04]]
            outline(cover,radius:0.0028,material:black,on:car)
            car.addChild(box([0.015,0.035,0.17],at:[side*0.87,0.54,1.89],material:UnlitMaterial(color:UIColor(red:0.5,green:0.16,blue:0.01,alpha:1))))
            for i in 0..<7 {
                car.addChild(box([0.23,0.004,0.012],at:[side*0.46,0.955,0.70+Float(i)*0.027],material:black))
            }
        }
        rod([-0.65,0.93,0.65],[-0.66,0.72,2.01],radius:0.0028,material:black,on:car)
        rod([0.65,0.93,0.65],[0.66,0.72,2.01],radius:0.0028,material:black,on:car)
    }

    private static func rear(on car: Entity) {
        car.addChild(box([1.73,0.20,0.09],at:[0,0.61,-2.39],material:paint))
        car.addChild(box([1.67,0.11,0.02],at:[0,0.67,-2.447],material:black))
        for side: Float in [-1,1] {
            for i in 0..<7 {
                car.addChild(box([0.072,0.056,0.012],at:[side*(0.22+Float(i)*0.085),0.68,-2.46],material:UnlitMaterial(color:UIColor(red:0.20,green:0,blue:0,alpha:1))))
            }
            car.addChild(box([0.05,0.16,0.1],at:[side*0.66,0.88,-2.09],material:paint))
            car.addChild(box([0.08,0.035,0.23],at:[side*0.72,0.275,-2.42],material:alloy))
        }
        car.addChild(box([1.82,0.055,0.26],at:[0,0.97,-2.12],material:paint))
        car.addChild(box([0.30,0.14,0.012],at:[0,0.51,-2.453],material:surface(.init(white:0.7,alpha:1),roughness:0.5)))
        let plate=ModelEntity(mesh:.generateText("KNIGHT",extrusionDepth:0.001,
                                               font:.monospacedSystemFont(ofSize:0.042,weight:.medium)),materials:[black])
        plate.orientation=simd_quatf(angle:.pi,axis:[0,1,0]);plate.position=[0.077,0.49,-2.465];car.addChild(plate)
    }

    private static func details(on car: Entity) {
        for side: Float in [-1,1] {
            let seam: [SIMD3<Float>] = [[side*0.917,0.85,0.47],[side*0.909,0.37,0.39],
                                      [side*0.90,0.37,-1.08],[side*0.93,0.86,-1.12]]
            outline(seam,radius:0.003,material:black,on:car)
            car.addChild(box([0.015,0.028,0.14],at:[side*0.94,0.82,-0.82],material:black))
            car.addChild(box([0.09,0.025,0.12],at:[side*0.84,1.02,0.27],material:paint))
            car.addChild(box([0.16,0.075,0.13],at:[side*0.94,1.05,0.25],material:paint))
            car.addChild(box([0.125,0.05,0.008],at:[side*0.94,1.055,0.18],material:alloy))
            // Thin rub strip stops at the wheel openings.
            rod([side*0.935,0.49,-0.90],[side*0.935,0.49,0.83],radius:0.006,material:black,on:car)
        }
        rod([0.81,0.84,-1.94],[0.82,1.46,-1.98],radius:0.002,material:trim,on:car)
    }

    private static func makeWheel(side: Float) -> Entity {
        let wheel=Entity();wheel.name="Turbocast wheel"
        let profile: [(Float,Float)] = [(-0.13,0.25),(-0.13,0.31),(-0.105,0.355),(-0.065,0.375),
                                       (0.065,0.375),(0.105,0.355),(0.13,0.31),(0.13,0.25)]
        var points:[SIMD3<Float>]=[];var indices:[UInt32]=[]
        for i in 0...96 {
            let angle=Float(i)/96*2 * .pi
            for (x,r) in profile {points.append([x,cos(angle)*r,sin(angle)*r])}
        }
        for i in 0..<96 {for j in 0..<(profile.count-1) {
            quad(&indices,i*profile.count+j,(i+1)*profile.count+j,(i+1)*profile.count+j+1,i*profile.count+j+1)
        }}
        wheel.addChild(mesh("Sculpted tire",points,indices,rubber))
        for x:Float in [-0.035,0.035] {
            let groove=torus(radius:0.374,tube:0.002,segments:96,rings:6,material:black)
            groove.position.x=x;wheel.addChild(groove)
        }
        let disc=ModelEntity(mesh:.generateCylinder(height:0.022,radius:0.249),materials:[trim])
        disc.orientation=simd_quatf(angle:.pi/2,axis:[0,0,1]);disc.position.x=side*0.128;wheel.addChild(disc)
        let lip=torus(radius:0.251,tube:0.010,segments:64,rings:8,material:alloy)
        lip.position.x=side*0.145;wheel.addChild(lip)
        var fins:[SIMD3<Float>]=[];var finFaces:[UInt32]=[]
        for i in 0..<24 {
            let angle=Float(i)/24*2 * .pi
            let base=fins.count
            for (r,a):(Float,Float) in [(0.11,angle),(0.235,angle+0.035),(0.235,angle+0.11),(0.11,angle+0.14)] {
                fins.append([side*0.146,cos(a)*r,sin(a)*r])
            }
            quad(&finFaces,base,base+1,base+2,base+3)
        }
        wheel.addChild(mesh("24 turbine fins",fins,finFaces,alloy))
        let hub=ModelEntity(mesh:.generateCylinder(height:0.026,radius:0.107),materials:[black])
        hub.orientation=disc.orientation;hub.position.x=side*0.155;wheel.addChild(hub)
        for i in 0..<5 {
            let angle=Float(i)/5*2 * .pi
            let bolt=ModelEntity(mesh:.generateSphere(radius:0.010),materials:[alloy])
            bolt.position=[side*0.174,cos(angle)*0.068,sin(angle)*0.068];wheel.addChild(bolt)
        }
        return wheel
    }

    // MARK: Geometry helpers
    private static func width(at z:Float)->Float {
        interpolate(z, [(-2.4,0.84),(-2.15,0.92),(-1.34,0.965),(-0.4,0.93),(0.5,0.93),(1.30,0.965),(2.0,0.91),(2.42,0.83)])
    }
    private static func deck(at z:Float)->Float {
        interpolate(z,[(-2.4,0.76),(-1.9,0.84),(-1.0,0.89),(0.4,0.95),(0.9,0.91),(1.5,0.84),(2.0,0.73),(2.42,0.58)])
    }
    private static func interpolate(_ value:Float,_ stops:[(Float,Float)])->Float {
        if value <= stops[0].0{return stops[0].1}
        for i in 1..<stops.count where value <= stops[i].0 {
            let (a,x)=stops[i-1],(b,y)=stops[i]
            let t=(value-a)/(b-a)
            let before=stops[max(0,i-2)],after=stops[min(stops.count-1,i+1)]
            let m0=(y-before.1)/(b-before.0)
            let m1=(after.1-x)/(after.0-a)
            let t2=t*t,t3=t2*t
            return (2*t3-3*t2+1)*x+(t3-2*t2+t)*(b-a)*m0
                + (-2*t3+3*t2)*y+(t3-t2)*(b-a)*m1
        }
        return stops.last!.1
    }
    private static func surface(_ color:UIColor,metallic:Float=0,roughness:Float=0.3)->PhysicallyBasedMaterial {
        var material=PhysicallyBasedMaterial()
        material.baseColor = .init(tint:color)
        material.metallic = .init(floatLiteral:metallic)
        material.roughness = .init(floatLiteral:roughness)
        material.clearcoat = .init(floatLiteral:metallic>0 ? 0.8:0)
        material.faceCulling = .none
        return material
    }
    private static func quad(_ indices:inout [UInt32],_ a:Int,_ b:Int,_ c:Int,_ d:Int) {
        indices += [UInt32(a),UInt32(b),UInt32(c),UInt32(a),UInt32(c),UInt32(d)]
    }
    private static func mesh(_ name:String,_ points:[SIMD3<Float>],_ indices:[UInt32],_ material:any Material)->ModelEntity {
        var normals=[SIMD3<Float>](repeating:.zero,count:points.count)
        for i in stride(from:0,to:indices.count,by:3) {
            let a=Int(indices[i]),b=Int(indices[i+1]),c=Int(indices[i+2])
            let n=simd_cross(points[b]-points[a],points[c]-points[a])
            normals[a]+=n;normals[b]+=n;normals[c]+=n
        }
        normals=normals.map{simd_length_squared($0)>0.00000001 ? simd_normalize($0):[0,1,0]}
        var descriptor=MeshDescriptor(name:name)
        descriptor.positions=MeshBuffers.Positions(points)
        descriptor.normals=MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        // All inputs are generated together above; a failed mesh should be visible during development.
        let resource=try! MeshResource.generate(from:[descriptor])
        let entity=ModelEntity(mesh:resource,materials:[material]);entity.name=name;return entity
    }
    private static func panel(_ name:String,_ points:[SIMD3<Float>],material:any Material)->ModelEntity {
        mesh(name,points,[0,1,2,0,2,3],material)
    }
    private static func box(_ size:SIMD3<Float>,at position:SIMD3<Float>,material:any Material)->ModelEntity {
        let radius=min(0.018,min(size.x,min(size.y,size.z))*0.25)
        let entity=ModelEntity(mesh:.generateBox(size:size,cornerRadius:radius),materials:[material]);entity.position=position;return entity
    }
    private static func rod(_ a:SIMD3<Float>,_ b:SIMD3<Float>,radius:Float,material:any Material,on parent:Entity) {
        let difference=b-a
        let entity=ModelEntity(mesh:.generateCylinder(height:simd_length(difference),radius:radius),materials:[material])
        entity.position=(a+b)/2;entity.orientation=simd_quatf(from:[0,1,0],to:simd_normalize(difference));parent.addChild(entity)
    }
    private static func outline(_ points:[SIMD3<Float>],radius:Float,material:any Material,on parent:Entity) {
        for i in points.indices {rod(points[i],points[(i+1)%points.count],radius:radius,material:material,on:parent)}
    }
    /// Torus lies in the YZ plane; its axle is X.
    private static func torus(radius:Float,tube:Float,segments:Int,rings:Int,material:any Material)->ModelEntity {
        var points:[SIMD3<Float>]=[];var indices:[UInt32]=[]
        for i in 0...segments {
            let a=Float(i)/Float(segments)*2 * .pi
            for j in 0...rings {
                let b=Float(j)/Float(rings)*2 * .pi
                let r=radius+tube*cos(b)
                points.append([tube*sin(b),r*cos(a),r*sin(a)])
            }
        }
        for i in 0..<segments {for j in 0..<rings {
            quad(&indices,i*(rings+1)+j,(i+1)*(rings+1)+j,(i+1)*(rings+1)+j+1,i*(rings+1)+j+1)
        }}
        return mesh("Torus detail",points,indices,material)
    }
}
