//
//  App_Click_CalApp.swift
//  App Click Cal
//
//  Created by Pushpendra on 24/05/25.
//

import SwiftUI

@main
struct App_Click_CalApp: App {
    private let GeminiService: GeminiService
    private let foodHistoryService: FoodHistoryService
    
    init() {
        // Temporarily hardcode the API key for testing
//        let apiKey = "Attached-In-Email"
        let apiKey = "AIzaSyBDER5T_AERkveeHox9aeqCOFIDNOpSjPo"
        // Initialize services
        self.GeminiService = App_Click_Cal.GeminiService(apiKey: apiKey)
        self.foodHistoryService = FoodHistoryService()
        
        // Print API key status for debugging (don't print the actual key)
        if apiKey.isEmpty {
            print("Warning: Gemini API key is not configured")
        } else {
            print("Gemini API key is configured")
        }
    }
    
    var body: some Scene {
        WindowGroup {
            TabView {
                FoodAnalysisView(
                    GeminiService: GeminiService,
                    foodHistoryService: foodHistoryService
                )
                .tabItem {
                    Label("Analyze", systemImage: "camera.fill")
                }
                
                FoodHistoryView(
                    GeminiService: GeminiService,
                    foodHistoryService: foodHistoryService
                )
                .tabItem {
                    Label("History", systemImage: "calendar")
                }
            }
        }
    }
}
