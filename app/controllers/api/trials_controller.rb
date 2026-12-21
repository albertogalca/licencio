# The app asks for this once its trial is over: the person leaves an email and a discount
# code goes to it. The ended trial on that device is what earns the code, so a caller who
# never tried the app gets nothing.
class Api::TrialsController < Api::BaseController
  # Sends email to a caller-supplied address, so throttle per IP against mail bombing.
  rate_limit to: 5, within: 1.minute, with: -> { head :too_many_requests }

  def discount
    return render_api_error(:trial_discount_unavailable) unless @product.trial_discount?
    return render_api_error(:missing_hardware_id) if params[:hardware_id].blank?
    return render_api_error(:trial_not_ended) unless @product.trial_ended_on?(params[:hardware_id])

    email = params[:email].to_s.strip.downcase
    return render_api_error(:invalid_email) unless email.match?(EMAIL_SHAPE)

    TrialDiscountJob.perform_later(@product, email,
      newsletter: ActiveModel::Type::Boolean.new.cast(params[:newsletter]) || false)
    render json: { sent: true }
  end
end
