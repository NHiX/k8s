
from PIL import Image, ImageDraw, ImageFont

def generate_ticket(filename="ticket.png"):
    # Create a blank white image
    img = Image.new('RGB', (400, 600), color = 'white')
    d = ImageDraw.Draw(img)

    # Use a clearer font
    try:
        # Path to a standard, clear font
        font_path = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        font = ImageFont.truetype(font_path, 15)
    except IOError:
        print(f"Font not found at {font_path}, using default font.")
        font = ImageFont.load_default()

    # Add text to the image
    d.text((10,10), "RESTAURANT 'CHEZ JULES'", fill=(0,0,0), font=font)
    d.text((10,40), "123 Rue de la Paix", fill=(0,0,0), font=font)
    d.text((10,60), "75001 PARIS", fill=(0,0,0), font=font)
    d.text((10,100), "Date: 24/10/2025", fill=(0,0,0), font=font)
    d.text((10,140), "1x Menu du jour   15.00", fill=(0,0,0), font=font)
    d.text((10,160), "1x Cafe gourmand   5.50", fill=(0,0,0), font=font)
    d.text((10,200), "-------------------------", fill=(0,0,0), font=font)
    d.text((10,220), "SOUS-TOTAL HT     20.50", fill=(0,0,0), font=font)
    d.text((10,240), "TVA (10%)          2.05", fill=(0,0,0), font=font)
    d.text((10,280), "TOTAL TTC         22.55", fill=(0,0,0), font=font)
    d.text((10,320), "Merci de votre visite !", fill=(0,0,0), font=font)

    # Save the image
    img.save(filename)
    print(f"Ticket image saved as {filename}")

if __name__ == "__main__":
    generate_ticket("tickets_a_traiter/ticket_1.png")
