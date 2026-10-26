//
//  ShavianKeyApp.swift
//  ShavianKey
//
//  Created by koteczek on 10/22/25.
//

import SwiftUI

@main
struct ShavianKeyApp: App {
    init() {
        ShavianFont.registerAll()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
