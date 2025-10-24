
# -*- coding: utf-8 -*-
from PIL import Image
import pytesseract
import re
import os
import pandas as pd

def ocr_core(filename):
    """
    Handles the core OCR processing of an image, including preprocessing.
    """
    img = Image.open(filename)
    img = img.convert('L') # Grayscale for better accuracy
    return pytesseract.image_to_string(img, lang='fra')

def clean_and_convert_amount(amount_str):
    """
    Cleans a string containing a monetary amount and converts it to a float.
    """
    if not amount_str: return None
    cleaned_str = amount_str.strip().replace(' ', '').replace(',', '.').replace('S', '5').replace('€', '')
    try:
        return float(cleaned_str)
    except ValueError:
        return None

def extract_ticket_data(text):
    """
    Extracts relevant information from the OCR text using regular expressions.
    """
    data = {}
    lines = [line.strip() for line in text.split('\n') if line.strip()]

    # --- Basic Information (Name, Location, Date) ---
    if lines:
        data['nom'] = lines[0] # Assume the first line is the name

        # Assume lines between name and date are the location
        location_lines = []
        for i in range(1, len(lines)):
            if re.search(r'date', lines[i], re.IGNORECASE):
                break
            location_lines.append(lines[i])
        data['lieu'] = ', '.join(location_lines) if location_lines else ''

    date_match = re.search(r'(\d{2}/\d{2}/\d{4})', text)
    if date_match:
        data['date'] = date_match.group(1)

    # --- Financial Information ---
    for line in text.split('\n'):
        if re.search(r'TOTAL\s*TTC', line, re.IGNORECASE):
            match = re.search(r'(\d[\d,.\s]*\d)', line)
            if match: data['total_ttc'] = clean_and_convert_amount(match.group(1))

        if re.search(r'SOUS-TOTAL\s*HT|TOTAL\s*HT', line, re.IGNORECASE):
            match = re.search(r'(\d[\d,.\s]*\d)', line)
            if match: data['total_ht'] = clean_and_convert_amount(match.group(1))

        if re.search(r'TVA', line, re.IGNORECASE):
            tva_match = re.search(r'\(?\s*(\d+)\s*%?\s*\)?\s*([\d,.\s]+\d)', line, re.IGNORECASE)
            if tva_match:
                data['tva_rate'] = int(tva_match.group(1))
                data['tva_amount'] = clean_and_convert_amount(tva_match.group(2))

    # --- Calculation Fallbacks ---
    if 'total_ht' not in data and 'total_ttc' in data and 'tva_amount' in data:
        data['total_ht'] = round(data['total_ttc'] - data['tva_amount'], 2)
    if 'tva_amount' not in data and 'total_ttc' in data and 'total_ht' in data:
        data['tva_amount'] = round(data['total_ttc'] - data['total_ht'], 2)

    return data

def validate_and_correct_data(data, filename):
    """
    Prompts the user to validate and correct the extracted data.
    NOTE: This function requires an interactive terminal to run.
    """
    print(f"\n--- Validation pour le ticket: {filename} ---")

    def get_input(prompt, default_value):
        # Format default value for display
        default_display = default_value if default_value is not None else ''
        user_input = input(f"{prompt} [{default_display}]: ")
        return user_input if user_input else default_value

    try:
        data['date'] = get_input("Date", data.get('date'))
        data['nom'] = get_input("Nom", data.get('nom'))
        data['lieu'] = get_input("Lieu", data.get('lieu'))
        data['tva_rate'] = float(get_input("Taux TVA (%)", data.get('tva_rate')))
        data['total_ht'] = float(get_input("Montant HT", data.get('total_ht')))
        data['total_ttc'] = float(get_input("Montant TTC", data.get('total_ttc')))
    except EOFError:
        print("\nWARN: Saisie non interactive détectée. Utilisation des valeurs par défaut.")
        # Populate with defaults if input() fails
        data['date'] = data.get('date', '')
        data['nom'] = data.get('nom', 'N/A')
        data['lieu'] = data.get('lieu', 'N/A')
        data['tva_rate'] = float(data.get('tva_rate', 0))
        data['total_ht'] = float(data.get('total_ht', 0.0))
        data['total_ttc'] = float(data.get('total_ttc', 0.0))

    print("------------------------------------------")
    return data

def export_to_excel(data, output_filename="export_notes_de_frais.xlsx"):
    """
    Exports the collected data to an Excel file.
    """
    if not data:
        print("Aucune donnée à exporter.")
        return

    df = pd.DataFrame(data)
    df = df[['date', 'nom', 'lieu', 'tva_rate', 'total_ht', 'total_ttc']]
    df.columns = ['Date', 'Nom', 'Lieu', 'Taux TVA', 'Montant HT', 'Montant TTC']
    df.to_excel(output_filename, index=False)
    print(f"\nDonnées exportées avec succès dans : {output_filename}")

if __name__ == '__main__':
    ticket_folder = 'tickets_a_traiter'
    processed_tickets = []

    image_files = [f for f in os.listdir(ticket_folder) if f.lower().endswith(('.png', '.jpg', '.jpeg'))]

    if not image_files:
        print(f"Aucun ticket à traiter dans le dossier '{ticket_folder}'.")
    else:
        for filename in image_files:
            image_path = os.path.join(ticket_folder, filename)

            extracted_text = ocr_core(image_path)
            extracted_data = extract_ticket_data(extracted_text)
            validated_data = validate_and_correct_data(extracted_data, filename)
            processed_tickets.append(validated_data)

        if processed_tickets:
            export_to_excel(processed_tickets)
