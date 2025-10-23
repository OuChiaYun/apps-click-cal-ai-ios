import Foundation
import UIKit

// MARK: - Error Types for Gemini

enum GeminiError: Error {
    case invalidURL
    case invalidResponse
    case apiError(String)
    case decodingError
    case invalidImageData
    case invalidAPIKey
    
    var localizedDescription: String {
        switch self {
        case .invalidURL:
            return "Invalid API URL"
        case .invalidResponse:
            return "Invalid response from Gemini API"
        case .apiError(let message):
            return "API Error: \(message)"
        case .decodingError:
            return "Failed to decode API response"
        case .invalidImageData:
            return "Invalid image data"
        case .invalidAPIKey:
            return "Invalid API key"
        }
    }
}

// MARK: - Gemini Service (drop-in replacement for OpenAIService)

/// A drop-in replacement for your previous OpenAIService.
/// It sends an image + prompt to Gemini and expects **pure JSON** back.
class GeminiService {
    private let apiKey: String
    /// REST endpoint for Google Generative Language API (AI Studio), multimodal
    /// You can switch the model to "gemini-2.5-pro" if you prefer higher quality.
    private let baseURL = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent"
    
    init(apiKey: String) {
        self.apiKey = apiKey
        print("GeminiService initialized with API key length: \(apiKey.count)")
    }
    
    /// Downscale and compress an image to reduce upload size.
    private func optimizeImage(_ imageData: Data) -> Data? {
        guard let image = UIImage(data: imageData) else { return nil }
        
        // Keep aspect ratio with a max dimension of 1024px
        let maxDimension: CGFloat = 1024
        let scale = min(maxDimension / image.size.width, maxDimension / image.size.height, 1.0)
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        
        UIGraphicsBeginImageContextWithOptions(newSize, false, 1.0)
        image.draw(in: CGRect(origin: .zero, size: newSize))
        let resizedImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        // JPEG compression to further reduce payload
        return resizedImage?.jpegData(compressionQuality: 0.7)
    }
    
    /// Analyze the given image and return a structured FoodItem
    /// - Parameter imageData: Original image data (JPEG/PNG)
    /// - Returns: Parsed FoodItem built from model's JSON output
    func analyzeFoodImage(_ imageData: Data) async throws -> FoodItem {
        // 1) Validate API key
        guard !apiKey.isEmpty else {
            print("Error: API key is empty")
            throw GeminiError.invalidAPIKey
        }
        
        // 2) Validate & optimize image
        guard let optimizedImageData = optimizeImage(imageData) else {
            print("Error: Failed to optimize image")
            throw GeminiError.invalidImageData
        }
        
        // 3) Build URL
        guard let url = URL(string: baseURL) else {
            print("Error: Invalid URL - \(baseURL)")
            throw GeminiError.invalidURL
        }
        
        // 4) Prepare base64
        let base64Image = optimizedImageData.base64EncodedString()
        print("Original image size: \(imageData.count) bytes")
        print("Optimized image size: \(optimizedImageData.count) bytes")
        print("Base64 image length: \(base64Image.count) characters")
        
        // 5) Prompt asking for a strict JSON structure
        //    We'll also enforce JSON via responseMimeType + responseSchema in generationConfig.
        let prompt = """
        You are a food analysis expert. Analyze this food image and provide detailed nutritional information.

        Output strictly as JSON matching the exact schema and no extra text:
        {
          "name": "Main food item name",
          "calories": <number>,
          "protein": <number>,
          "carbs": <number>,
          "fat": <number>,
          "ingredients": [
            {
              "name": "ingredient name",
              "amount": <number>,
              "unit": "g|ml|...",
              "calories": <number>
            }
          ]
        }

        Be specific with names, use standard units (g for solids, ml for liquids),
        include all visible ingredients, and ensure numbers are numbers (not strings).
        """
        
        // 6) Define a response schema to force structured JSON from Gemini
        let responseSchema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "name": ["type": "STRING"],
                "calories": ["type": "NUMBER"],
                "protein": ["type": "NUMBER"],
                "carbs": ["type": "NUMBER"],
                "fat": ["type": "NUMBER"],
                "ingredients": [
                    "type": "ARRAY",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "name": ["type": "STRING"],
                            "amount": ["type": "NUMBER"],
                            "unit": ["type": "STRING"],
                            "calories": ["type": "NUMBER"]
                        ],
                        "required": ["name", "amount", "unit", "calories"]
                    ]
                ]
            ],
            "required": ["name", "calories", "protein", "carbs", "fat", "ingredients"]
        ]
        
        // 7) Build the request body for Gemini generateContent
        //    - contents[].parts[] can mix text + inline_data (base64 image)
        //    - generationConfig enforces JSON output
        let requestBody: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": prompt],
                    [
                        "inline_data": [
                            "mime_type": "image/jpeg",
                            "data": base64Image
                        ]
                    ]
                ]
            ]],
            "generationConfig": [
                "maxOutputTokens": 4096,
                "responseMimeType": "application/json",
                "responseSchema": responseSchema
            ]
        ]
        
        // 8) Build URLRequest
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // AI Studio recommends x-goog-api-key header (or ?key= query)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
            print("Request body size: \(request.httpBody?.count ?? 0) bytes")
        } catch {
            print("Error serializing request body: \(error)")
            throw GeminiError.invalidResponse
        }
        
        // 9) Send request
        do {
            print("Sending request to Gemini API...")
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                print("Error: Invalid HTTP response")
                throw GeminiError.invalidResponse
            }
            print("Received response with status code: \(httpResponse.statusCode)")
            
            // Print raw response for debugging
            if let responseString = String(data: data, encoding: .utf8) {
                print("API Response: \(responseString)")
            }
            
            // 10) Handle non-2xx
            if !(200...299).contains(httpResponse.statusCode) {
                if let errorResponse = try? JSONDecoder().decode(GeminiErrorResponse.self, from: data) {
                    print("API Error: \(errorResponse.error.message)")
                    throw GeminiError.apiError(errorResponse.error.message)
                }
                print("HTTP Error: \(httpResponse.statusCode)")
                throw GeminiError.apiError("HTTP \(httpResponse.statusCode)")
            }
            
            // 11) Decode Gemini response -> extract the text parts
            let decoder = JSONDecoder()
            let geminiResponse = try decoder.decode(GeminiResponse.self, from: data)
            
            guard
                let firstCandidate = geminiResponse.candidates?.first,
                let parts = firstCandidate.content?.parts, !parts.isEmpty
            else {
                print("Error: Missing candidates or parts")
                throw GeminiError.decodingError
            }
            
            // Concatenate all text parts (usually only one)
            let combinedText = parts.compactMap { $0.text }.joined()
            guard let jsonData = combinedText.data(using: .utf8) else {
                print("Error: Failed to convert text to Data")
                throw GeminiError.decodingError
            }
            
            // Print parsed JSON for debugging
            if let jsonString = String(data: jsonData, encoding: .utf8) {
                print("Parsed JSON: \(jsonString)")
            }
            
            // 12) Decode into your app's schema (same as before)
            let foodData = try decoder.decode(FoodAnalysisResponse.self, from: jsonData)
            
            // 13) Map to your domain model
            return FoodItem(
                name: foodData.name,
                calories: foodData.calories,
                protein: foodData.protein,
                carbs: foodData.carbs,
                fat: foodData.fat,
                imageData: imageData,
                ingredients: foodData.ingredients.map {
                    Ingredient(name: $0.name, amount: $0.amount, unit: $0.unit, calories: $0.calories)
                }
            )
        } catch let error as GeminiError {
            print("Gemini Error: \(error.localizedDescription)")
            throw error
        } catch {
            print("Unexpected error: \(error)")
            throw GeminiError.apiError(error.localizedDescription)
        }
    }
}

// MARK: - Gemini Minimal Response Models

/// Minimal response model for Gemini generateContent.
/// We only care about candidates -> content -> parts -> text.
struct GeminiResponse: Codable {
    let candidates: [Candidate]?
    
    struct Candidate: Codable {
        let content: Content?
    }
    struct Content: Codable {
        let parts: [Part]?
    }
    struct Part: Codable {
        let text: String?
    }
}

/// Error wrapper returned by Gemini when non-2xx status codes occur.
struct GeminiErrorResponse: Codable {
    let error: GError
    struct GError: Codable {
        let code: Int?
        let message: String
        let status: String?
    }
}

// MARK: - Your existing output model (unchanged)

struct FoodAnalysisResponse: Codable {
    let name: String
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let ingredients: [IngredientResponse]
    
    struct IngredientResponse: Codable {
        let name: String
        let amount: Double
        let unit: String
        let calories: Double
    }
}

